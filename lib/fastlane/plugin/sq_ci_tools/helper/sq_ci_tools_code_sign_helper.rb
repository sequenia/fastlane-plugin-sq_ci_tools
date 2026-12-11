require 'digest'
require 'fileutils'
require 'openssl'
require 'pathname'
require 'plist'
require 'time'
require 'xcodeproj'

require 'fastlane/action'
require 'fastlane_core/ui/ui'
require 'fastlane_core/provisioning_profile'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class SqCiToolsCodeSignHelper
      PROFILE_TYPE_LABELS = {
        "appstore" => "AppStore",
        "development" => "Development",
        "adhoc" => "AdHoc",
        "enterprise" => "InHouse",
        "developer_id" => "Direct"
      }.freeze

      IGNORED_ENTITLEMENT_KEYS = %w[
        application-identifier
        com.apple.developer.team-identifier
        get-task-allow
        beta-reports-active
        keychain-access-groups
      ].freeze

      PRESENCE_ONLY_ENTITLEMENT_KEYS = %w[
        aps-environment
      ].freeze

      ASSOCIATED_DOMAINS_KEY = "com.apple.developer.associated-domains".freeze

      def self.profile_type_label(code_signing_type)
        PROFILE_TYPE_LABELS.fetch(code_signing_type.to_s, code_signing_type.to_s)
      end

      def self.canonical_profile_name(app_identifier, code_signing_type)
        "match #{profile_type_label(code_signing_type)} #{app_identifier}"
      end

      def self.profile_filename(app_identifier, code_signing_type)
        "#{profile_type_label(code_signing_type)}_#{app_identifier}.mobileprovision"
      end

      def self.certificate_id(certificate_path)
        File.basename(certificate_path, ".cer")
      end

      def self.exported_certificate_path(output_path)
        certificates = Dir.glob(File.join(output_path, "*.cer"))
        UI.user_error!("Match did not export a distribution certificate to #{output_path}") if certificates.empty?
        if certificates.count > 1
          UI.user_error!("Match exported several certificates to #{output_path}: #{certificates.map { |path| File.basename(path) }.join(', ')}")
        end
        certificates.first
      end

      def self.exported_profile_path(output_path, app_identifier, code_signing_type)
        path = File.join(output_path, profile_filename(app_identifier, code_signing_type))
        UI.user_error!("Match did not export a provisioning profile to #{path}") unless File.exist?(path)
        path
      end

      def self.regeneration_reasons(profile:, repository_certificate:, app_identifier:, code_signing_type:, target_entitlements:, now: Time.now)
        reasons = []
        reasons << "provisioning profile is expired" if expired_time?(profile["ExpirationDate"], now)
        reasons << "repository certificate is expired" if certificate_expired?(repository_certificate, now)
        unless certificate_matches?(profile["DeveloperCertificates"], repository_certificate)
          reasons << "provisioning profile certificate does not match the repository certificate"
        end
        canonical_name = canonical_profile_name(app_identifier, code_signing_type)
        reasons << "provisioning profile name '#{profile['Name']}' is not '#{canonical_name}'" unless profile["Name"] == canonical_name
        if target_entitlements && !entitlements_covered?(profile["Entitlements"] || {}, target_entitlements, team_id(profile))
          reasons << "provisioning profile does not cover target entitlements"
        end
        reasons
      end

      def self.certificate_matches?(profile_certificates, repository_certificate)
        expected = certificate_digest(repository_certificate)
        Array(profile_certificates).any? do |certificate|
          certificate_digest(certificate_bytes(certificate)) == expected
        end
      rescue OpenSSL::X509::CertificateError
        false
      end

      def self.certificate_expired?(repository_certificate, now = Time.now)
        certificate = OpenSSL::X509::Certificate.new(repository_certificate)
        expired_time?(certificate.not_after, now)
      rescue OpenSSL::X509::CertificateError
        true
      end

      def self.entitlements_covered?(profile_entitlements, target_entitlements, team_id)
        return true if target_entitlements.nil? || target_entitlements.empty?

        target_entitlements.all? do |key, value|
          entitlement_covered?(key.to_s, value, profile_entitlements, team_id)
        end
      end

      def self.blocking_profile?(name:, certificate_ids:, canonical_name:, expected_certificate_id:)
        return false unless name == canonical_name || name.start_with?("#{canonical_name} ")
        return false if certificate_ids.nil?

        !certificate_ids.map(&:to_s).include?(expected_certificate_id.to_s)
      end

      def self.target_entitlements(project_path:, target_name:, configuration_name:)
        path = entitlements_path(project_path, target_name, configuration_name)
        return nil if path.nil?

        UI.user_error!("Entitlements file not found at #{path}") unless File.exist?(path)
        Plist.parse_xml(path) || {}
      end

      def self.delete_blocking_profiles(app_identifier:, expected_certificate_id:, code_signing_type:)
        require 'spaceship'

        canonical_name = canonical_profile_name(app_identifier, code_signing_type)
        profiles = Spaceship::ConnectAPI::Profile.all(
          filter: { name: canonical_name },
          includes: "bundleId,certificates"
        )

        profiles.each do |profile|
          next if foreign_bundle_id?(profile, app_identifier)

          certificate_ids = portal_certificate_ids(profile)
          next unless blocking_profile?(
            name: profile.name,
            certificate_ids: certificate_ids,
            canonical_name: canonical_name,
            expected_certificate_id: expected_certificate_id
          )

          UI.important("Deleting provisioning profile '#{profile.name}' because it is not signed by certificate '#{expected_certificate_id}'")
          profile.delete!
        end
      end

      def self.entitlements_path(project_path, target_name, configuration_name)
        project = Xcodeproj::Project.open(project_path)
        target = project.native_targets.find { |native_target| native_target.name == target_name }
        return nil if target.nil?

        configuration = target.build_configurations.find { |build_configuration| build_configuration.name == configuration_name }
        return nil if configuration.nil?

        raw = configuration.resolve_build_setting("CODE_SIGN_ENTITLEMENTS")
        return nil if raw.nil? || raw.strip.empty?

        project_directory = File.dirname(project_path)
        relative = raw.delete('"')
        relative = relative.gsub("$(SRCROOT)", project_directory)
        relative = relative.gsub("${SRCROOT}", project_directory)
        relative = relative.gsub("$(PROJECT_DIR)", project_directory)
        relative = relative.gsub("${PROJECT_DIR}", project_directory)
        return relative if Pathname.new(relative).absolute?

        File.expand_path(relative, project_directory)
      end

      def self.entitlement_covered?(key, target_value, profile_entitlements, team_identifier)
        return true if IGNORED_ENTITLEMENT_KEYS.include?(key)
        return false unless profile_entitlements.key?(key)

        profile_value = profile_entitlements[key]
        return true if PRESENCE_ONLY_ENTITLEMENT_KEYS.include?(key)
        return associated_domains_covered?(target_value, profile_value, team_identifier) if key == ASSOCIATED_DOMAINS_KEY
        return arrays_covered?(target_value, profile_value, team_identifier) if target_value.is_a?(Array)
        return true if profile_value == true

        expand_value(target_value, team_identifier) == expand_value(profile_value, team_identifier)
      end

      def self.associated_domains_covered?(target_value, profile_value, team_identifier)
        return true if profile_value == true
        return arrays_covered?(target_value, profile_value, team_identifier) if target_value.is_a?(Array) && profile_value.is_a?(Array)

        expand_value(target_value, team_identifier) == expand_value(profile_value, team_identifier)
      end

      def self.arrays_covered?(target_value, profile_value, team_identifier)
        return false unless profile_value.is_a?(Array)

        target_items = expand_value(target_value, team_identifier)
        profile_items = expand_value(profile_value, team_identifier)
        (target_items - profile_items).empty?
      end

      def self.expand_value(value, team_identifier)
        case value
        when Array
          value.map { |item| expand_value(item, team_identifier) }
        when String
          prefix = "#{team_identifier}."
          value.gsub("$(AppIdentifierPrefix)", prefix)
               .gsub("${AppIdentifierPrefix}", prefix)
               .gsub("$(TeamIdentifierPrefix)", prefix)
               .gsub("${TeamIdentifierPrefix}", prefix)
        else
          value
        end
      end

      def self.team_id(profile)
        identifiers = profile["TeamIdentifier"]
        return identifiers.first if identifiers.is_a?(Array)

        identifiers
      end

      def self.expired_time?(value, now)
        return false if value.nil?
        return value <= now if value.is_a?(Time)

        time = value.respond_to?(:to_time) ? value.to_time : Time.parse(value.to_s)
        time <= now
      end

      def self.certificate_bytes(certificate)
        return certificate.string if certificate.respond_to?(:string)

        certificate
      end

      def self.certificate_digest(bytes)
        Digest::SHA1.hexdigest(OpenSSL::X509::Certificate.new(bytes).to_der)
      end

      def self.foreign_bundle_id?(profile, app_identifier)
        bundle_id = profile.bundle_id
        return false if bundle_id.nil? || !bundle_id.respond_to?(:identifier)

        bundle_id.identifier != app_identifier
      end

      def self.portal_certificate_ids(profile)
        certificates = profile.certificates
        certificates = profile.fetch_all_certificates if certificates.nil? || certificates.empty?
        return nil if certificates.nil?

        certificates.map(&:id)
      end

      private_class_method :entitlement_covered?, :associated_domains_covered?, :arrays_covered?, :expand_value,
                           :team_id, :expired_time?, :certificate_bytes, :certificate_digest, :foreign_bundle_id?,
                           :portal_certificate_ids, :entitlements_path
    end
  end
end
