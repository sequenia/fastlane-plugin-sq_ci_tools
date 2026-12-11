require 'fastlane/action'
require 'fileutils'
require 'tmpdir'

require_relative '../helper/sq_ci_tools_helper'
require_relative '../helper/sq_ci_tools_code_sign_helper'
require_relative '../options/keychain'
require_relative '../options/ios_app'
require_relative '../options/code_signing'

module Fastlane
  module Actions
    class SqCiToolsSetupIosCodeSignAction < Action
      def self.run(params)
        other_action.sq_ci_tools_prepare_keychain

        ENV['MATCH_PASSWORD'] = params[:certificates_password]

        targets = Helper::SqCiToolsHelper.get_xcodeproj_targets(params[:project_path], params[:scheme])
        app_identifiers = targets.map { |_, app_identifier| app_identifier }
        output_path = Dir.mktmpdir("sq-ci-match")

        begin
          install_code_signing(params, app_identifiers, output_path, false)
          if recreate_profiles?(params, targets, output_path)
            delete_blocking_profiles(params, app_identifiers, output_path)
            install_code_signing(params, app_identifiers, output_path, true)
          end
        ensure
          FileUtils.remove_entry(output_path) if File.exist?(output_path)
        end

        targets.each do |target, app_identifier|
          Helper::SqCiToolsHelper.add_target_attributes(
            target_name: target,
            project_path: params[:project_path]
          )

          other_action.update_code_signing_settings(
            use_automatic_signing: false,
            path: params[:project_path],
            bundle_identifier: app_identifier,
            profile_name: lane_context[SharedValues::MATCH_PROVISIONING_PROFILE_MAPPING][app_identifier],
            code_sign_identity: params[:code_sign_identity],
            targets: [target],
            build_configurations: [params[:scheme]]
          )
        end
      end

      def self.install_code_signing(params, app_identifiers, output_path, force)
        other_action.sync_code_signing(
          type: params[:code_signing_type],
          git_url: params[:certificates_repo],
          keychain_name: params[:keychain_name],
          keychain_password: params[:keychain_password],
          skip_confirmation: true,
          app_identifier: app_identifiers,
          force: force,
          verbose: params[:verbose],
          generate_apple_certs: params[:generate_apple_certs],
          readonly: false,
          renew_expired_certs: true,
          fail_on_name_taken: true,
          clone_branch_directly: true,
          shallow_clone: true,
          output_path: output_path
        )
      end

      def self.recreate_profiles?(params, targets, output_path)
        if manual_force?
          UI.important("SQ_CI_MATCH_FORCE is set, provisioning profiles will be recreated")
          return true
        end

        certificate = File.binread(Helper::SqCiToolsCodeSignHelper.exported_certificate_path(output_path))
        reasons = {}
        targets.each do |target, app_identifier|
          profile_path = Helper::SqCiToolsCodeSignHelper.exported_profile_path(output_path, app_identifier, params[:code_signing_type])
          profile = FastlaneCore::ProvisioningProfile.parse(profile_path)
          target_reasons = Helper::SqCiToolsCodeSignHelper.regeneration_reasons(
            profile: profile,
            repository_certificate: certificate,
            app_identifier: app_identifier,
            code_signing_type: params[:code_signing_type],
            target_entitlements: Helper::SqCiToolsCodeSignHelper.target_entitlements(
              project_path: params[:project_path],
              target_name: target,
              configuration_name: params[:scheme]
            )
          )
          reasons[app_identifier] = target_reasons unless target_reasons.empty?
        end

        return false if reasons.empty?

        reasons.each do |app_identifier, target_reasons|
          UI.important("Recreating provisioning profile for '#{app_identifier}': #{target_reasons.join(', ')}")
        end
        true
      end

      def self.delete_blocking_profiles(params, app_identifiers, output_path)
        certificate_path = Helper::SqCiToolsCodeSignHelper.exported_certificate_path(output_path)
        expected_certificate_id = Helper::SqCiToolsCodeSignHelper.certificate_id(certificate_path)
        app_identifiers.each do |app_identifier|
          Helper::SqCiToolsCodeSignHelper.delete_blocking_profiles(
            app_identifier: app_identifier,
            expected_certificate_id: expected_certificate_id,
            code_signing_type: params[:code_signing_type]
          )
        end
      end

      def self.manual_force?
        ENV["SQ_CI_MATCH_FORCE"].to_s.downcase == "true"
      end

      def self.description
        'Setup code sign of iOS application'
      end

      def self.details
        ''
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(
            key: :scheme,
            description: 'Scheme for build',
            optional: false,
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :verbose,
            optional: true,
            type: Boolean,
            default_value: false
          ),
          FastlaneCore::ConfigItem.new(
            key: :generate_apple_certs,
            optional: true,
            type: Boolean,
            default_value: true
          )
        ] +
          Options::CodeSigning.options +
          Options::Keychain.options +
          Options::IosApp.options
      end

      def self.return_value
        ''
      end

      def self.authors
        ['Semen Kologrivov']
      end

      def self.is_supported?(_)
        true
      end
    end
  end
end
