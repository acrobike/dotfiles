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

def selected_models(group)
  raise SetupError, 'model group must be core or all' unless %w[core all].include?(group)
  read_models.select { |entry| group == 'all' || entry[:group] == 'core' }
end

def package_snapshot
  content = File.read(File.join(SETUP_DIR, 'Brewfile'))
  entries = content.lines.each_with_index.map { |line, index| parse_package(line, index + 1) }.compact
  manual = content.lines.map { |line| line.strip.delete_prefix('# manual: ') if line.strip.start_with?('# manual: ') }.compact
  [entries, manual, content]
end

def installed_packages(kind)
  case kind
  when 'tap' then capture('brew', 'tap').lines.map(&:strip)
  when 'mas' then capture('mas', 'list').lines.map { |line| line.split.first }.compact
  else brew_inventory(kind)
  end
end

def copy_candidate(root, entry)
  return unless root
  path = File.realpath(File.join(root, entry[:file]))
  prefix = root.end_with?('/') ? root : "#{root}/"
  path if path.start_with?(prefix) && File.file?(path)
rescue SystemCallError
  nil
end

def copy_root(path)
  return unless path
  raise SetupError, 'copy source directory is unavailable' unless File.directory?(path)
  File.realpath(path)
end

def model_arguments(args)
  group = args.shift || 'core'
  root = nil
  unless args.empty?
    raise SetupError, 'expected --copy-from DIRECTORY' unless args.length == 2 && args.first == '--copy-from'
    root = copy_root(args.last)
  end
  [group, root]
end

def preview(args)
  group, root = model_arguments(args)
  models = selected_models(group)
  packages, manual, = package_snapshot
  puts 'Packages'
  puts 'No package entries selected.' if packages.empty? && manual.empty?
  packages.group_by(&:first).each do |kind, entries|
    installed = begin
      installed_packages(kind)
    rescue SetupError
      nil
    end
    entries.each do |_, name|
      status = if !installed
                 'status unavailable; check prerequisite'
               elsif installed.include?(name)
                 'installed'
               else
                 'absent; install with Homebrew Bundle'
               end
      row(kind, name, status)
    end
  end
  manual.each { |note| row('manual', note) }
  puts "Models (#{group})"
  puts 'No model entries selected.' if models.empty?
  models.each do |entry|
    target = File.join(MODEL_ROOT, entry[:destination])
    source = copy_candidate(root, entry) if entry[:source] == 'copy'
    status = if File.exist?(target) || File.symlink?(target)
               'present; restore checks provenance'
             elsif entry[:source] == 'hf'
               "absent; download #{entry[:repo]}/#{entry[:file]} at #{entry[:revision]}"
             elsif source
               "absent; copy #{entry[:file]}"
             else
               "absent; supply copy source for #{entry[:file]}"
             end
    size_path = File.file?(target) ? target : source
    row(entry[:destination], status, size_path ? "#{File.size(size_path)} bytes" : 'size unknown')
  end
end

def check_shareable(approved = nil)
  %w[Brewfile models.tsv].each do |name|
    begin
      staged = capture('git', '-C', ROOT, 'show', ":#{name}")
      matches = if approved
                  expected = File.join(approved, name)
                  File.file?(expected) && File.binread(expected) == staged.b
                elsif name == "Brewfile"
                  staged == "# Reviewed shareable software entries go here.\n# This checkout has no approved software entries yet.\n"
                else
                  staged == "#{HEADER}\n"
                end
    rescue SetupError
      matches = false
    end
    raise SetupError, "#{name} differs from the owner-approved shareable file or is unavailable" unless matches
  end
  puts 'Staged manifests match the owner-approved shareable files.'
end

begin
  case ARGV.first
  when "inventory"
    raise SetupError, "inventory takes no arguments" unless ARGV.length == 1
    inventory
  when "preview"
    preview(ARGV.drop(1))
  when "check-shareable"
    raise SetupError, "expected an owner-approved directory" unless ARGV.length <= 2
    check_shareable(ARGV[1])
  else
    raise SetupError, "Usage: mac-setup inventory | preview [core|all] [--copy-from DIRECTORY] | check-shareable [APPROVED_DIR]"
  end
rescue SetupError, SystemCallError => e
  warn e.message
  exit 1
end
