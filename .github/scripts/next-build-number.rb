#!/usr/bin/env ruby
# frozen_string_literal: true

# Prints the next build number for a marketing version:
#   max(project build number, highest build already in App Store Connect for that version + 1)
#
# Usage: next-build-number.rb <bundle-id> <marketing-version> <project-build-number>
# Env:   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
#
# Only the Ruby standard library is used, so it runs on a bare GitHub macOS image.

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"

bundle_id, marketing_version, project_build = ARGV
abort "usage: #{$PROGRAM_NAME} <bundle-id> <marketing-version> <project-build-number>" unless project_build

def b64url(data) = Base64.urlsafe_encode64(data, padding: false)

def token
  key = OpenSSL::PKey::EC.new(File.read(ENV.fetch("ASC_KEY_PATH")))
  now = Time.now.to_i
  header = { alg: "ES256", kid: ENV.fetch("ASC_KEY_ID"), typ: "JWT" }
  payload = { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
  signing_input = "#{b64url(header.to_json)}.#{b64url(payload.to_json)}"
  der = key.sign(OpenSSL::Digest.new("SHA256"), signing_input)
  # JWS wants the raw 64-byte r||s, not the DER sequence OpenSSL returns.
  raw = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\0")[-32, 32] }.join
  "#{signing_input}.#{b64url(raw)}"
end

TOKEN = token

def get(url)
  uri = URI(url)
  request = Net::HTTP::Get.new(uri)
  request["Authorization"] = "Bearer #{TOKEN}"
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  abort "App Store Connect #{response.code} for #{uri.path}: #{response.body}" unless response.is_a?(Net::HTTPSuccess)
  JSON.parse(response.body)
end

base = "https://api.appstoreconnect.apple.com/v1"
app = get("#{base}/apps?filter[bundleId]=#{URI.encode_www_form_component(bundle_id)}&fields[apps]=bundleId")["data"]
  .find { |a| a.dig("attributes", "bundleId") == bundle_id }
abort "No App Store Connect app with bundle ID #{bundle_id}" unless app

highest = 0
url = "#{base}/builds?filter[app]=#{app['id']}" \
      "&filter[preReleaseVersion.version]=#{URI.encode_www_form_component(marketing_version)}" \
      "&fields[builds]=version&limit=200"
while url
  page = get(url)
  page["data"].each { |b| highest = [highest, b.dig("attributes", "version").to_i].max }
  url = page.dig("links", "next")
end

next_build = [Integer(project_build), highest + 1].max
warn "#{bundle_id} #{marketing_version}: highest uploaded #{highest}, project #{project_build} -> #{next_build}"
puts next_build
