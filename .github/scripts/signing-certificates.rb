#!/usr/bin/env ruby
# frozen_string_literal: true

# Keeps CI from piling up signing certificates in the Apple developer account.
#
# A fresh runner has no private keys, so automatic signing makes Xcode create a new
# development certificate on every run. Nothing removes it afterwards, and the
# account eventually hits its certificate limit.
#
#   signing-certificates.rb snapshot <file>   record the certificate IDs that exist now
#   signing-certificates.rb cleanup  <file>   revoke the certificates this run created
#
# A certificate is revoked only if both hold:
#   - its ID is not in the snapshot taken before the build, and
#   - its private key is in this runner's keychain (matched by SHA-1 fingerprint).
# The second check means a certificate somebody else created while the job was
# running is never touched: its key is not on this machine.
#
# Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
#
# Only the Ruby standard library is used, so it runs on a bare GitHub macOS image.

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"

BASE = "https://api.appstoreconnect.apple.com/v1"

def b64url(data) = Base64.urlsafe_encode64(data, padding: false)

def token
  @token ||= begin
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
end

def request(method, url)
  uri = URI(url)
  req = method.new(uri)
  req["Authorization"] = "Bearer #{token}"
  Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
end

def certificates
  list = []
  url = "#{BASE}/certificates?limit=200" \
        "&fields[certificates]=certificateType,displayName,serialNumber,certificateContent"
  while url
    response = request(Net::HTTP::Get, url)
    raise "App Store Connect #{response.code} listing certificates: #{response.body}" unless response.is_a?(Net::HTTPSuccess)

    page = JSON.parse(response.body)
    list.concat(page["data"])
    url = page.dig("links", "next")
  end
  list
end

# SHA-1 fingerprints of the code signing identities (certificate + private key) in the keychain.
def keychain_fingerprints(output = `security find-identity -p codesigning 2>/dev/null`)
  output.scan(/\b\h{40}\b/).map(&:upcase).uniq
end

def fingerprint(certificate)
  content = certificate.dig("attributes", "certificateContent")
  content && OpenSSL::Digest::SHA1.hexdigest(Base64.decode64(content)).upcase
end

# Certificates created during this run: absent from the snapshot and backed by a key on this machine.
def created_here(all, snapshot_ids, fingerprints)
  all.reject { |c| snapshot_ids.include?(c["id"]) }
     .select { |c| fingerprints.include?(fingerprint(c)) }
end

def describe(certificate)
  a = certificate["attributes"]
  "#{a['certificateType']} \"#{a['displayName']}\" serial #{a['serialNumber']}"
end

def snapshot(path)
  ids = certificates.map { |c| c["id"] }
  File.write(path, JSON.generate(ids))
  warn "Recorded #{ids.size} existing certificate(s)"
end

def cleanup(path)
  unless File.exist?(path)
    warn "No snapshot at #{path}; nothing to clean up"
    return
  end

  targets = created_here(certificates, JSON.parse(File.read(path)), keychain_fingerprints)
  warn "#{targets.size} certificate(s) created by this run"
  failed = targets.reject do |certificate|
    response = request(Net::HTTP::Delete, "#{BASE}/certificates/#{certificate['id']}")
    ok = response.is_a?(Net::HTTPSuccess)
    warn(ok ? "Revoked #{describe(certificate)}" : "App Store Connect #{response.code} revoking #{describe(certificate)}: #{response.body}")
    ok
  end
  raise "#{failed.size} certificate(s) could not be revoked" unless failed.empty?
end

if $PROGRAM_NAME == __FILE__
  command, path = ARGV
  abort "usage: #{$PROGRAM_NAME} snapshot|cleanup <file>" unless %w[snapshot cleanup].include?(command) && path

  begin
    send(command, path)
  rescue StandardError => e
    # Never fail the upload over bookkeeping; a warning keeps the leak visible.
    puts "::warning title=Signing certificate #{command}::#{e.message.gsub(/\s+/, ' ')}"
  end
end
