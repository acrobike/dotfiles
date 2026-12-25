require 'json'
require 'tmpdir'
require 'tempfile'
require 'timeout'
require 'find'

ROOT = File.expand_path(__dir__)
MODEL_ROOT = File.join(Dir.home, 'models')
SETUP_DIR = ENV.fetch('MAC_SETUP_MANIFEST_DIR', ROOT)
HEADER = "group\tsource\trepo\trevision\tfile\tdestination".freeze

class SetupError < StandardError; end

def capture(tool, *args, env: {}, seconds: 15)
  Tempfile.create('mac-setup') do |output|
    pid = Process.spawn(env, tool, *args, out: output, err: File::NULL, pgroup: true)
    begin
      _, status = Timeout.timeout(seconds) { Process.wait2(pid) }
    rescue Timeout::Error
      Process.kill('KILL', -pid) rescue nil
      Process.wait(pid) rescue nil
      raise SetupError, 'timed out'
    end
    raise SetupError, 'command failed' unless status.success?
    output.rewind
    output.read
  end
rescue Errno::ENOENT
  raise SetupError, 'adapter missing'
end

def clean_field(value)
  value.to_s.gsub(/[[:cntrl:]]/, '?')
end

def row(*values)
  puts values.map { |value| clean_field(value) }.join("\t")
end

def report_adapter(manager)
  entries = yield
  row('-', manager, '-', 'empty') if entries.empty?
  entries.each { |entry| row(entry[0], manager, entry[1], entry[2] || 'unlisted') }
rescue SetupError, JSON::ParserError, KeyError, TypeError
  row('-', manager, '-', "unavailable (#{$!.is_a?(SetupError) ? $!.message : 'unexpected output'})")
end

def model_files
  return [] unless File.directory?(MODEL_ROOT)
  files = []
  Find.find(MODEL_ROOT, ignore_error: false) do |path|
    files << path if File.file?(path) || (File.symlink?(path) && !File.directory?(path))
  end
  files.sort
end

def brew_inventory(kind)
  capture('brew', 'list', "--#{kind}").lines.map(&:strip).reject(&:empty?)
end

def inventory
  packages = read_packages(optional: true)
  models = read_models(optional: true).map { |entry| entry[:destination] }
  row('item', 'manager', 'location', 'manifest status')
  %w[formula cask].each do |kind|
    report_adapter("brew #{kind}") do
      names = brew_inventory(kind)
      location = names.empty? ? nil : capture('brew', kind == 'formula' ? '--cellar' : '--caskroom').strip
      names.map do |name|
        status = packages.include?([kind, name]) ? 'listed' : 'unlisted (may be a dependency)'
        [name, File.join(location, name.split('/').last), status]
      end
    end
  end
  report_adapter('mas') do
    capture('mas', 'list').lines.map do |line|
      id, name = line.strip.split(/\s+/, 2)
      raise SetupError, 'unexpected output' unless id && id.match?(/\A\d+\z/) && name
      title = name.sub(/\s+\([^()]+\)\z/, '')
      paths = [File.join('/Applications', "#{title}.app"), File.join(Dir.home, 'Applications', "#{title}.app")]
      ["#{id} #{name}", paths.find { |path| File.directory?(path) } || 'unknown',
       packages.any? { |kind, value| kind == 'mas' && value == id } ? 'listed' : 'unlisted']
    end
  end
  Dir.mktmpdir('mac-setup-cache') do |cache|
    report_adapter('uv') do
      env = { 'UV_CACHE_DIR' => File.join(cache, 'uv') }
      listing = capture('uv', 'tool', 'list', env: env)
      bin = capture('uv', 'tool', 'dir', '--bin', env: env).strip
      listing.scan(/^(\S+) v\S+\s*$/).map { |name,| [name, bin] }
    end
    report_adapter('npm') do
      env = { 'npm_config_cache' => File.join(cache, 'npm') }
      result = JSON.parse(capture('npm', 'list', '-g', '--depth=0', '--json', env: env))
      bin = capture('npm', 'root', '-g', env: env).strip
      result.fetch('dependencies', {}).keys.map { |name| [name, File.join(bin, name)] }
    end
  end
  report_adapter('cargo') do
    root = ENV['CARGO_INSTALL_ROOT'] || ENV['CARGO_HOME'] || File.join(Dir.home, '.cargo')
    capture('cargo', 'install', '--list').scan(/^(\S+) v[^\n]+:\s*$/).map { |name,| [name, File.join(root, 'bin')] }
  end
  report_adapter('hf cache') do
    result = JSON.parse(capture('hf', 'cache', 'ls', '--format', 'json'))
    raise SetupError, 'unexpected output' unless result.is_a?(Array)
    result.map do |entry|
      id = entry['repo_id'] || entry['id']
      raise SetupError, 'unexpected output' unless id
      [id, entry['repo_path'] || entry['path'] || 'unknown', 'cache entry']
    end
  end
  report_adapter('model file') do
    model_files.map do |path|
      relative = path.delete_prefix("#{MODEL_ROOT}/")
      [relative, path, models.include?(relative) ? 'listed' : 'unlisted (source unknown)']
    end
  end
  puts 'Direct installations without receipts may require a reviewed manual entry.'
end

def read_packages(optional: false)
  path = File.join(SETUP_DIR, 'Brewfile')
  return [] if optional && !File.exist?(path)
  File.readlines(path).each_with_index.map { |line, index| parse_package(line, index + 1) }.compact
end

def parse_package(line, number)
  line = line.strip
  return if line.empty? || line.start_with?('#')
  case line
  when /\A(brew|cask|tap) "([\w@.+-]+(?:\/[\w@.+-]+){0,2})"\z/
    [$1 == 'brew' ? 'formula' : $1, $2]
  when /\Amas "[^"\\]+", id: (\d+)\z/
    ['mas', $1]
  else
    raise SetupError, "unsupported Brewfile entry on line #{number}"
  end
end

def safe_relative?(path)
  path && !path.empty? && !path.match?(/[[:cntrl:]\\]/) &&
    path.split('/', -1).all? { |part| !['', '.', '..'].include?(part) }
end

def read_models(optional: false)
  path = File.join(SETUP_DIR, 'models.tsv')
  return [] if optional && !File.exist?(path)
  lines = File.readlines(path, chomp: true)
  raise SetupError, 'invalid models.tsv header' unless lines.shift == HEADER
  destinations = {}
  lines.each_with_index.map do |line, index|
    group, source, repo, revision, file, destination = fields = line.split("\t", -1)
    valid_source = case source
                   when 'copy' then repo == '-' && revision == '-'
                   when 'hf' then repo.match?(/\A[\w.-]+\/[\w.-]+\z/) && revision.match?(/\A[0-9a-f]{40}\z/)
                   end if fields.size == 6
    unless valid_source && %w[core optional].include?(group) && safe_relative?(file) && safe_relative?(destination)
      raise SetupError, "invalid model entry on line #{index + 2}"
    end
    raise SetupError, "duplicate model destination on line #{index + 2}" if destinations[destination]
    destinations[destination] = true
    { group: group, source: source, repo: repo, revision: revision, file: file, destination: destination }
  end
end

begin
  case ARGV
  when ['inventory'] then inventory
  else raise SetupError, 'Usage: mac-setup inventory'
  end
rescue SetupError, SystemCallError => e
  warn e.message
  exit 1
end
