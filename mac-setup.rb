require 'json'
require 'tmpdir'
require 'tempfile'
require 'timeout'
require 'find'
require 'digest'
require 'fileutils'

ROOT = File.expand_path(__dir__)
MODEL_ROOT = File.join(Dir.home, 'models')
STATE_DIR = '.mac-setup'.freeze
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
    Find.prune if path == File.join(MODEL_ROOT, STATE_DIR)
    files << path if File.file?(path) || (File.symlink?(path) && !File.directory?(path))
  end
  files.sort
end

def brew_inventory(kind, *flags)
  capture('brew', 'list', "--#{kind}", '--full-name', *flags).lines.map(&:strip).reject(&:empty?)
end

def inventory
  packages = read_packages(optional: true)
  manifest = read_models(optional: true)
  models = manifest.map { |entry| entry[:destination] }
  row('item', 'manager', 'location', 'manifest status')
  %w[formula cask].each do |kind|
    report_adapter("brew #{kind}") do
      names = brew_inventory(kind)
      location = names.empty? ? nil : capture('brew', kind == 'formula' ? '--cellar' : '--caskroom').strip
      dependencies = begin
        kind == 'formula' && !names.empty? ? brew_inventory(kind, '--no-installed-on-request') : []
      rescue SetupError
        []
      end
      names.map do |name|
        status = if packages.include?([kind, name])
                   'listed'
                 elsif dependencies.include?(name)
                   'unlisted (installed as a dependency)'
                 else
                   'unlisted'
                 end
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
      repo = entry['repo_id']
      type = entry['repo_type']
      location = entry['repo_path'] || entry['path'] || hf_repo_path(type, repo) || 'unknown'
      status = manifest.any? { |model| model[:source] == 'hf' && model[:repo] == repo && type == 'model' }
      [id, location, status ? 'repository listed' : 'unlisted (cache entry)']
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
  when /\Amas "[^"\\#[:cntrl:]]+", id: (\d+)\z/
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
                   when 'hf' then repo.match?(/\A[\w][\w.-]*\/[\w][\w.-]*\z/) && revision.match?(/\A[0-9a-f]{40}\z/)
                   end if fields.size == 6
    reserved = destination && destination.split('/').first.to_s.downcase == STATE_DIR
    unless !reserved && valid_source && %w[core optional].include?(group) && safe_relative?(file) && safe_relative?(destination)
      raise SetupError, "invalid model entry on line #{index + 2}"
    end
    key = destination.unicode_normalize(:nfd).downcase
    raise SetupError, "duplicate model destination on line #{index + 2}" if destinations[key]
    destinations[key] = true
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

def hf_repo_path(type, repo)
  return unless %w[model dataset space].include?(type) && repo && safe_relative?(repo)
  cache_home = ENV['XDG_CACHE_HOME'] || File.join(Dir.home, '.cache')
  hf_home = ENV['HF_HOME'] || File.join(cache_home, 'huggingface')
  cache = ENV['HF_HUB_CACHE'] || ENV['HUGGINGFACE_HUB_CACHE'] || File.join(hf_home, 'hub')
  File.expand_path(File.join(cache, "#{type}s--#{repo.gsub('/', '--')}"))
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
    cached = if entry[:source] == 'hf'
               File.join(hf_repo_path('model', entry[:repo]), 'snapshots', entry[:revision], entry[:file])
             end
    size_path = [target, source, cached].compact.find { |path| File.file?(path) }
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

def restore_packages
  packages, manual, content = package_snapshot
  manual.each { |note| row('manual', note) }
  if packages.empty?
    puts 'No package entries selected.'
    return
  end
  unless command_available?('brew')
    raise SetupError, 'Homebrew is required. Install it from https://brew.sh/, follow its shell setup instructions, then retry.'
  end
  needs_store = packages.any? { |kind, _| kind == 'mas' }
  store_unavailable = needs_store && !command_available?('mas')
  lines = content.lines.map(&:strip).reject { |line| line.empty? || line.start_with?('#') }
  if store_unavailable
    lines.reject! { |line| line.start_with?('mas ') }
    warn 'App Store entries pending. Install mas, sign in to the App Store, then retry or install those entries manually.'
  end
  env = { 'HOMEBREW_NO_AUTO_UPDATE' => '1', 'HOMEBREW_NO_INSTALL_CLEANUP' => '1' }
  unless lines.empty?
    Tempfile.create(['mac-setup', '.brewfile']) do |file|
      file.puts(lines)
      file.flush
      args = ['--no-upgrade', "--file=#{file.path}"]
      if system(env, 'brew', 'bundle', 'check', *args, out: File::NULL, err: File::NULL)
        puts 'Selected packages already installed.'
      elsif !system(env, 'brew', 'bundle', 'install', *args)
        warn 'For an unresolved App Store entry, sign in and acquire the app in the App Store, then retry.' if needs_store
        raise SetupError, 'Homebrew Bundle reported a failure. Review its output and retry package restore.'
      end
    end
  end
  raise SetupError, 'App Store package restore is incomplete.' if store_unavailable
end

def command_available?(tool)
  ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).any? do |dir|
    path = File.join(dir, tool)
    File.file?(path) && File.executable?(path)
  end
end

def real_directory(path, mode = 0o755)
  begin
    Dir.mkdir(path, mode)
  rescue Errno::EEXIST
    # Another restore may have created the directory before taking the lock.
  end
  raise SetupError, "expected a real directory at #{path}" unless File.lstat(path).directory?
  path
end

def model_target(destination)
  directories = destination.split('/')
  filename = directories.pop
  parent = directories.reduce(MODEL_ROOT) do |path, part|
    real_directory(File.join(path, part))
  end
  File.join(parent, filename)
end

def model_receipt(state, entry)
  File.join(state, "#{Digest::SHA256.hexdigest(entry.fetch(:destination))}.json")
end

def receipt_matches?(receipt, entry, target)
  return false unless File.lstat(target).file? && File.lstat(receipt).file?
  record = JSON.parse(File.read(receipt))
  record.is_a?(Hash) && record['entry'] == JSON.parse(entry.to_json) &&
    record['bytes'] == File.size(target) && record['sha256'] == Digest::SHA256.file(target).hexdigest
rescue Errno::ENOENT, JSON::ParserError
  false
end

def save_receipt(receipt, entry, staged)
  record = { entry: entry, bytes: File.size(staged), sha256: Digest::SHA256.file(staged).hexdigest }
  Tempfile.create('receipt', File.dirname(receipt)) do |file|
    file.write(JSON.generate(record))
    file.flush
    file.fsync
    File.rename(file.path, receipt)
  end
end

def stage_model(entry, root, stage)
  if entry[:source] == 'copy'
    source = copy_candidate(root, entry)
    raise SetupError, "supply --copy-from DIRECTORY containing #{entry[:file]}" unless source
    target = File.join(stage, 'payload')
    before = File.stat(source)
    FileUtils.copy_file(source, target)
    after = File.stat(source)
    unless before.ino == after.ino && before.dev == after.dev && before.size == File.size(target) &&
           before.size == after.size && before.mtime == after.mtime && before.ctime == after.ctime
      raise SetupError, 'copy source changed during transfer; retry with a stable source'
    end
  else
    unless command_available?('hf')
      raise SetupError, 'Install the Hugging Face CLI (for example, brew install hf), then retry.'
    end
    result = system('hf', 'download', '--revision', entry[:revision], '--local-dir', stage,
                    '--', entry[:repo], entry[:file], out: File::NULL, err: File::NULL)
    raise SetupError, 'Hugging Face download failed; check connectivity and repository access, then retry' unless result
    target = File.join(stage, entry[:file])
  end
  unless File.file?(target) && File.realpath(target) == File.join(File.realpath(stage), target.delete_prefix("#{stage}/")) && File.size(target).positive?
    raise SetupError, 'transfer did not produce a complete file at the expected path'
  end
  target
end

def restore_model(state, entry, root)
  destination = entry[:destination]
  target = model_target(destination)
  receipt = model_receipt(state, entry)
  if File.exist?(target) || File.symlink?(target)
    raise SetupError, 'existing file conflicts with the selected entry; move it aside to retry' unless receipt_matches?(receipt, entry, target)
    row(destination, 'already restored')
    return
  end

  Dir.mktmpdir('transfer-', state) do |stage|
    staged = stage_model(entry, root, stage)
    File.open(staged, 'rb', &:fsync)
    # The receipt records the staged bytes. An interrupted link leaves no final file.
    save_receipt(receipt, entry, staged)
    File.link(staged, target)
  end
  row(destination, 'restored')
rescue Errno::EEXIST
  raise SetupError, 'destination already exists; existing file was preserved'
end

def restore_models(args)
  group, root = model_arguments(args)
  models = selected_models(group)
  if models.empty?
    puts "No model entries selected for #{group}."
    return
  end
  state = real_directory(File.join(real_directory(MODEL_ROOT), STATE_DIR), 0o700)
  raise SetupError, 'restore state must be owned by you and private' unless File.stat(state).uid == Process.uid && (File.stat(state).mode & 0o077).zero?
  File.open(File.join(state, 'lock'), File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lock|
    raise SetupError, 'another model restore is active; retry when it finishes' unless lock.flock(File::LOCK_EX | File::LOCK_NB)
    # A killed restore may leave an unpublished temporary directory.
    Dir.children(state).grep(/\Atransfer-/).each do |name|
      FileUtils.remove_entry_secure(File.join(state, name))
    end
    failed = false
    models.each do |entry|
      begin
        restore_model(state, entry, root)
      rescue SetupError, SystemCallError => e
        warn "#{clean_field(entry[:destination])}: #{e.message}"
        failed = true
      end
    end
    raise SetupError, 'Model restore is incomplete. Resolve the reported items and retry.' if failed
  end
end

begin
  case ARGV.first
  when "inventory"
    raise SetupError, "inventory takes no arguments" unless ARGV.length == 1
    inventory
  when "preview"
    preview(ARGV.drop(1))
  when "restore"
    if ARGV == ["restore", "packages"]
      restore_packages
    elsif ARGV[1] == "models" && ARGV[2]
      restore_models(ARGV.drop(2))
    else
      raise SetupError, "Usage: mac-setup restore packages | restore models core|all [--copy-from DIRECTORY]"
    end
  when "check-shareable"
    raise SetupError, "expected an owner-approved directory" unless ARGV.length <= 2
    check_shareable(ARGV[1])
  else
    raise SetupError, "Usage: mac-setup inventory | preview [core|all] [--copy-from DIRECTORY] | restore ... | check-shareable [APPROVED_DIR]"
  end
rescue SetupError, SystemCallError => e
  warn e.message
  exit 1
end
