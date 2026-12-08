#!/usr/bin/env ruby
# frozen_string_literal: true

# Prints the next build number for a marketing version: one more than the highest of
#   - the builds App Store Connect lists for that version, and
#   - the builds earlier runs of this workflow recorded as uploaded,
# and never lower than the project's own build number.
#
# App Store Connect takes several minutes to list a build after its upload, so a
# second run started in that window would pick the same number and be rejected.
# Each successful upload therefore leaves a workflow artifact named
# testflight-build-<version>-<build>, which GitHub lists at once.
#
# Usage: next-build-number.rb <bundle-id> <marketing-version> <project-build-number>
# Env:   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
#        GITHUB_TOKEN, GITHUB_REPOSITORY (optional; without them only App Store Connect is asked)
#
# Only the Ruby standard library is used, so it runs on a bare GitHub macOS image.

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"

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

def get(url)
  @token ||= token
  uri = URI(url)
  request = Net::HTTP::Get.new(uri)
  request["Authorization"] = "Bearer #{@token}"
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  abort "App Store Connect #{response.code} for #{uri.path}: #{response.body}" unless response.is_a?(Net::HTTPSuccess)
  JSON.parse(response.body)
end

# Highest build App Store Connect lists for the version; 0 when it lists none.
def highest_listed(bundle_id, marketing_version)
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
  highest
end

def artifact_name(marketing_version, build) = "testflight-build-#{marketing_version}-#{build}"

# Highest build among artifact names recorded for the version; 0 when there is none.
def highest_recorded(artifact_names, marketing_version)
  pattern = /\A#{Regexp.escape(artifact_name(marketing_version, ''))}(\d+)\z/
  artifact_names.filter_map { |name| name[pattern, 1]&.to_i }.max || 0
end

# Names of the repository's most recent workflow artifacts. An upload from the last
# few minutes is always among them; older ones App Store Connect already lists.
# Best effort: without a token, or if GitHub cannot be reached, this is empty.
def recent_artifact_names
  token = ENV["GITHUB_TOKEN"].to_s
  repository = ENV["GITHUB_REPOSITORY"].to_s
  return [] if token.empty? || repository.empty?

  uri = URI("https://api.github.com/repos/#{repository}/actions/artifacts?per_page=100")
  request = Net::HTTP::Get.new(uri)
  request["Authorization"] = "Bearer #{token}"
  request["Accept"] = "application/vnd.github+json"
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  unless response.is_a?(Net::HTTPSuccess)
    warn "GitHub #{response.code} listing artifacts; using App Store Connect only"
    return []
  end

  JSON.parse(response.body).fetch("artifacts", []).reject { |a| a["expired"] }.map { |a| a["name"].to_s }
rescue StandardError => e
  warn "Could not list GitHub artifacts (#{e.message}); using App Store Connect only"
  []
end

def next_build(project_build, listed, recorded) = [Integer(project_build), listed + 1, recorded + 1].max

if $PROGRAM_NAME == __FILE__
  bundle_id, marketing_version, project_build = ARGV
  abort "usage: #{$PROGRAM_NAME} <bundle-id> <marketing-version> <project-build-number>" unless project_build

  listed = highest_listed(bundle_id, marketing_version)
  recorded = highest_recorded(recent_artifact_names, marketing_version)
  build = next_build(project_build, listed, recorded)
  warn "#{bundle_id} #{marketing_version}: App Store Connect lists #{listed}, " \
       "this workflow recorded #{recorded}, project #{project_build} -> #{build}"
  puts build
end
