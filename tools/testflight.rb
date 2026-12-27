# encoding: utf-8
# Открывает последнюю сборку внутренней группе TestFlight. Ответ о шифровании
# берёт из прошлой сборки, где его дал владелец: сам ничего не заявляет.
require 'openssl'; require 'json'; require 'net/http'
$stdout.sync = true

body = ENV['KEY'].delete("\r").lines.reject { |l| l.include?('PRIVATE KEY') }.join.gsub(/\s/, '')
KEY = OpenSSL::PKey.read("-----BEGIN PRIVATE KEY-----\n#{body.scan(/.{1,64}/).join("\n")}\n-----END PRIVATE KEY-----\n")

def token
  b64 = ->(x) { [x].pack('m0').tr('+/', '-_').delete('=') }
  now = Time.now.to_i
  head = { alg: 'ES256', kid: ENV['KEY_ID'].strip, typ: 'JWT' }
  load = { iss: ENV['ISSUER'].strip, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' }
  data = [head, load].map { |h| b64.(JSON.generate(h)) }.join('.')
  der = KEY.sign(OpenSSL::Digest.new('SHA256'), data)
  raw = OpenSSL::ASN1.decode(der).value.map { |i| i.value.to_s(2).rjust(32, "\0") }.join
  "#{data}.#{b64.(raw)}"
end

def api(kind, path, body = nil)
  uri = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
  req = Net::HTTP.const_get(kind).new(uri, 'Authorization' => "Bearer #{token}", 'Content-Type' => 'application/json')
  req.body = JSON.generate(body) if body
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
  abort "#{kind} #{path}: #{res.code} #{res.body}" unless res.code.start_with?('2')
  res.body.to_s.empty? ? {} : JSON.parse(res.body)
end

app = api('Get', "apps?filter%5BbundleId%5D=#{ENV['BUNDLE']}")['data'][0]['id']
# Без этой возможности Apple не примет ни одного уведомления.
bundle = api('Get', "bundleIds?filter%5Bidentifier%5D=#{ENV['BUNDLE']}")['data'].find { |b| b['attributes']['identifier'] == ENV['BUNDLE'] }
able = api('Get', "bundleIds/#{bundle['id']}/bundleIdCapabilities")['data'].map { |c| c['attributes']['capabilityType'] }
puts "Возможности приложения: #{able.join(', ')}"
puts 'ВНИМАНИЕ: уведомления для приложения не включены' unless able.include?('PUSH_NOTIFICATIONS')
builds = []
20.times do
  builds = api('Get', "builds?filter%5Bapp%5D=#{app}&sort=-uploadedDate&limit=10")['data']
  break if builds[0]['attributes']['processingState'] != 'PROCESSING'
  puts 'Apple ещё обрабатывает сборку'
  sleep 30
end
builds.each { |b| puts [b['attributes']['version'], b['attributes']['processingState'], b['attributes']['usesNonExemptEncryption'].inspect].join(' ') }
last = builds[0]
abort 'Сборка не готова' unless last['attributes']['processingState'] == 'VALID'
if last['attributes']['usesNonExemptEncryption'].nil?
  known = builds.map { |b| b['attributes']['usesNonExemptEncryption'] }.compact.first
  abort 'Прошлого ответа о шифровании нет, ответить должен владелец' if known.nil?
  api('Patch', "builds/#{last['id']}", { data: { type: 'builds', id: last['id'], attributes: { usesNonExemptEncryption: known } } })
  puts "Ответ о шифровании: как в прошлой сборке (#{known})"
end
groups = api('Get', "betaGroups?filter%5Bapp%5D=#{app}")['data'].select { |g| g['attributes']['isInternalGroup'] }
groups.each do |g|
  puts "Группа «#{g['attributes']['name']}», сама получает все сборки: #{g['attributes']['hasAccessToAllBuilds']}"
  next if g['attributes']['hasAccessToAllBuilds']
  api('Post', "betaGroups/#{g['id']}/relationships/builds", { data: [{ type: 'builds', id: last['id'] }] })
end
puts "Состояние: #{api('Get', "builds/#{last['id']}/buildBetaDetail")['data']['attributes']['internalBuildState']}"
