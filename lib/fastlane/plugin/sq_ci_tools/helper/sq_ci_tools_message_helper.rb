require 'fastlane/action'
require 'fastlane_core/ui/ui'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    class SqCiToolsMessageHelper
      def self.value(hash, key)
        return nil if hash.nil?
        return hash[key] if hash.key?(key)

        string_key = key.to_s
        return hash[string_key] if hash.key?(string_key)

        symbol_key = key.to_sym
        return hash[symbol_key] if hash.key?(symbol_key)

        nil
      end

      def self.truncate_to_last_line(text:, limit:)
        body = text.to_s
        return body if body.length <= limit

        newline = body.rindex("\n", limit)
        candidate = if newline && newline > 0
                      body[0...newline]
                    else
                      body[0, limit]
                    end
        candidate = body[0, limit] if candidate.nil? || candidate.empty?
        UI.important("Message was truncated from #{body.length} to #{candidate.length} characters")
        candidate
      end
    end
  end
end
