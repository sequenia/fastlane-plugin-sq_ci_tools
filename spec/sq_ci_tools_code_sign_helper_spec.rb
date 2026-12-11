require "openssl"
require "stringio"

describe Fastlane::Helper::SqCiToolsCodeSignHelper do
  def build_certificate(not_after:)
    key = OpenSSL::PKey::RSA.new(2048)
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = rand(1..1_000_000)
    certificate.subject = OpenSSL::X509::Name.parse("/CN=Apple Distribution")
    certificate.issuer = certificate.subject
    certificate.public_key = key.public_key
    certificate.not_before = Time.now - 3600
    certificate.not_after = not_after
    certificate.sign(key, OpenSSL::Digest::SHA256.new)
    certificate
  end

  def profile_for(name:, certificate:, entitlements: {}, expiration: Time.now + 86_400)
    {
      "Name" => name,
      "ExpirationDate" => expiration,
      "TeamIdentifier" => ["TEAMID"],
      "DeveloperCertificates" => [StringIO.new(certificate.to_der)],
      "Entitlements" => entitlements
    }
  end

  def reasons_for(profile, certificate, entitlements = nil)
    described_class.regeneration_reasons(
      profile: profile,
      repository_certificate: certificate.to_der,
      app_identifier: "com.example.app",
      code_signing_type: "appstore",
      target_entitlements: entitlements
    )
  end

  before(:all) do
    @current_certificate = build_certificate(not_after: Time.now + 86_400)
    @previous_certificate = build_certificate(not_after: Time.now + 86_400)
  end

  describe ".canonical_profile_name" do
    it "uses the match AppStore name" do
      expect(described_class.canonical_profile_name("com.example.app", "appstore")).to(eq("match AppStore com.example.app"))
    end
  end

  describe ".regeneration_reasons" do
    it "does not recreate a current canonical profile signed by the repository certificate" do
      profile = profile_for(name: "match AppStore com.example.app", certificate: @current_certificate)

      expect(reasons_for(profile, @current_certificate)).to(eq([]))
    end

    it "recreates a profile signed by another certificate" do
      profile = profile_for(name: "match AppStore com.example.app", certificate: @previous_certificate)

      expect(reasons_for(profile, @current_certificate)).to(include("provisioning profile certificate does not match the repository certificate"))
    end

    it "recreates a profile whose name has a timestamp suffix" do
      profile = profile_for(name: "match AppStore com.example.app 1796727816", certificate: @current_certificate)

      expect(reasons_for(profile, @current_certificate)).to(include("provisioning profile name 'match AppStore com.example.app 1796727816' is not 'match AppStore com.example.app'"))
    end

    it "recreates an expired profile" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        expiration: Time.now - 60
      )

      expect(reasons_for(profile, @current_certificate)).to(include("provisioning profile is expired"))
    end

    it "treats aps-environment as present regardless of development or production" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        entitlements: { "aps-environment" => "production" }
      )

      expect(reasons_for(profile, @current_certificate, { "aps-environment" => "development" })).to(eq([]))
    end

    it "recreates a profile that does not include every app group" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        entitlements: {
          "com.apple.security.application-groups" => ["TEAMID.group.demo"]
        }
      )
      entitlements = {
        "com.apple.security.application-groups" => [
          "$(AppIdentifierPrefix)group.demo",
          "$(AppIdentifierPrefix)group.extra"
        ]
      }

      expect(reasons_for(profile, @current_certificate, entitlements)).to(include("provisioning profile does not cover target entitlements"))
    end

    it "accepts app groups after expanding the team prefix" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        entitlements: {
          "com.apple.security.application-groups" => ["TEAMID.group.demo"]
        }
      )

      expect(reasons_for(profile, @current_certificate, { "com.apple.security.application-groups" => ["$(AppIdentifierPrefix)group.demo"] })).to(eq([]))
    end

    it "treats associated domains as covered when the profile only allows the entitlement" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        entitlements: { "com.apple.developer.associated-domains" => true }
      )
      entitlements = { "com.apple.developer.associated-domains" => ["applinks:example.com"] }

      expect(reasons_for(profile, @current_certificate, entitlements)).to(eq([]))
    end

    it "ignores provisioning profile service keys that are not requested by the target" do
      profile = profile_for(
        name: "match AppStore com.example.app",
        certificate: @current_certificate,
        entitlements: {
          "application-identifier" => "TEAMID.com.example.app",
          "get-task-allow" => false,
          "beta-reports-active" => true,
          "keychain-access-groups" => ["TEAMID.*"]
        }
      )

      expect(reasons_for(profile, @current_certificate, { "keychain-access-groups" => ["$(AppIdentifierPrefix)com.example.app"] })).to(eq([]))
    end
  end

  describe ".blocking_profile?" do
    it "selects a canonical profile signed by another certificate" do
      expect(described_class.blocking_profile?(
        name: "match AppStore com.example.app",
        certificate_ids: ["TKVJFAWNLT"],
        canonical_name: "match AppStore com.example.app",
        expected_certificate_id: "KDWM7KDG6N"
      )).to(eq(true))
    end

    it "selects a timestamped profile signed by another certificate" do
      expect(described_class.blocking_profile?(
        name: "match AppStore com.example.app 1796727816",
        certificate_ids: ["TKVJFAWNLT"],
        canonical_name: "match AppStore com.example.app",
        expected_certificate_id: "KDWM7KDG6N"
      )).to(eq(true))
    end

    it "keeps a profile signed by the repository certificate" do
      expect(described_class.blocking_profile?(
        name: "match AppStore com.example.app",
        certificate_ids: ["KDWM7KDG6N"],
        canonical_name: "match AppStore com.example.app",
        expected_certificate_id: "KDWM7KDG6N"
      )).to(eq(false))
    end

    it "keeps a profile for another application" do
      expect(described_class.blocking_profile?(
        name: "match AppStore com.example.other",
        certificate_ids: ["TKVJFAWNLT"],
        canonical_name: "match AppStore com.example.app",
        expected_certificate_id: "KDWM7KDG6N"
      )).to(eq(false))
    end

    it "does not delete a profile when its certificates could not be read" do
      expect(described_class.blocking_profile?(
        name: "match AppStore com.example.app",
        certificate_ids: nil,
        canonical_name: "match AppStore com.example.app",
        expected_certificate_id: "KDWM7KDG6N"
      )).to(eq(false))
    end
  end
end
