require "spec_helper"
require "json"
require "pathname"
require "tmpdir"
require "language_pack/ruby"

class PnpmYarnProvisioningRuby < LanguagePack::Ruby
  def initialize(app_path:, webpacker:, yarn_preinstalled: false)
    @app_path = app_path
    webpacker_present = webpacker
    @bundler = Object.new
    @bundler.define_singleton_method(:has_gem?) do |name|
      name == "webpacker" && webpacker_present
    end
    @metadata = {}
    @yarn_installer = Struct.new(:version, :name).new("1.22.22", "yarn-1.22.22")
    @yarn_preinstalled = yarn_preinstalled
  end

  def yarn_preinstalled?
    @yarn_preinstalled
  end

  def set_export_default(*)
  end

  def warn(*)
  end
end

describe "Ruby buildpack Yarn provisioning" do
  around do |example|
    original_uv_use_io_uring = ENV["UV_USE_IO_URING"]
    original_pnpm_projects = ENV["RUBY_BUILDPACK_PNPM_PROJECTS"]
    ENV.delete("RUBY_BUILDPACK_PNPM_PROJECTS")
    example.run
  ensure
    ENV["UV_USE_IO_URING"] = original_uv_use_io_uring if original_uv_use_io_uring
    ENV.delete("UV_USE_IO_URING") unless original_uv_use_io_uring
    ENV["RUBY_BUILDPACK_PNPM_PROJECTS"] = original_pnpm_projects if original_pnpm_projects
    ENV.delete("RUBY_BUILDPACK_PNPM_PROJECTS") unless original_pnpm_projects
  end

  def with_app(package_json: :absent, yarn_lock: false, pnpm_lock: false)
    Dir.mktmpdir do |dir|
      path = Pathname(dir)
      unless package_json == :absent
        contents = package_json.is_a?(String) ? package_json : JSON.generate(package_json)
        path.join("package.json").write(contents)
      end
      path.join("yarn.lock").write("") if yarn_lock
      path.join("pnpm-lock.yaml").write("lockfileVersion: '9.0'\n") if pnpm_lock
      yield dir
    end
  end

  def yarn_binaries(app_path, webpacker: true, yarn_preinstalled: false)
    PnpmYarnProvisioningRuby.new(
      app_path: app_path,
      webpacker: webpacker,
      yarn_preinstalled: yarn_preinstalled
    ).send(:add_yarn_binary)
  end

  def add_pnpm_project(app_root, relative_path, package_manager: "pnpm@9.15.9", yarn_lock: false)
    project_root = Pathname(app_root).join(relative_path)
    project_root.mkpath
    project_root.join("package.json").write(JSON.generate("packageManager" => package_manager))
    project_root.join("pnpm-lock.yaml").write("lockfileVersion: '9.0'\n")
    project_root.join("yarn.lock").write("") if yarn_lock
  end

  def with_pnpm_projects(projects)
    original_pnpm_projects = ENV["RUBY_BUILDPACK_PNPM_PROJECTS"]
    ENV["RUBY_BUILDPACK_PNPM_PROJECTS"] = projects
    yield
  ensure
    ENV["RUBY_BUILDPACK_PNPM_PROJECTS"] = original_pnpm_projects if original_pnpm_projects
    ENV.delete("RUBY_BUILDPACK_PNPM_PROJECTS") unless original_pnpm_projects
  end

  def with_pnpm_projects_in_env_dir(projects)
    user_env_hash = LanguagePack::ShellHelpers.user_env_hash
    original_user_env_hash = user_env_hash.dup
    user_env_hash.clear

    Dir.mktmpdir do |env_dir|
      Pathname(env_dir).join("RUBY_BUILDPACK_PNPM_PROJECTS").write(projects)
      LanguagePack::ShellHelpers.initialize_env(env_dir)
      yield
    end
  ensure
    user_env_hash.clear
    user_env_hash.merge!(original_user_env_hash)
  end

  def expect_invalid_pnpm_projects
    expect { yield }.to raise_error(
      RuntimeError,
      "Invalid RUBY_BUILDPACK_PNPM_PROJECTS: roots must be relative and stay within the app; " \
        "each needs an exact pnpm packageManager and pnpm-lock.yaml, with no app or selected-root yarn.lock"
    )
  end

  it "skips Webpacker-triggered Yarn for exact pnpm packageManager pins" do
    ["pnpm@9.15.9", "pnpm@9.15.9+sha512.ABC+/=", "pnpm@10.0.0-rc.1"].each do |pin|
      with_app(package_json: {"packageManager" => pin}, pnpm_lock: true) do |dir|
        expect(yarn_binaries(dir)).to eq([])
      end
    end
  end

  it "keeps Webpacker-triggered Yarn for absent, invalid, unpinned, or non-pnpm manifests" do
    manifests = [
      :absent,
      "{",
      [],
      nil,
      {},
      {"packageManager" => "yarn@1.22.22"},
      {"packageManager" => "npm@10.0.0"},
      {"packageManager" => "pnpm@latest"},
      {"packageManager" => "pnpm@^9.15.9"},
      {"packageManager" => "pnpm@09.15.9"},
      {"packageManager" => 9}
    ]

    manifests.each do |manifest|
      with_app(package_json: manifest, pnpm_lock: true) do |dir|
        expect(yarn_binaries(dir)).to eq(["yarn-1.22.22"])
      end
    end
  end

  it "does not treat a pnpm pin without pnpm-lock.yaml as a completed migration" do
    with_app(package_json: {"packageManager" => "pnpm@9.15.9"}) do |dir|
      expect(yarn_binaries(dir)).to eq(["yarn-1.22.22"])
    end
  end

  it "keeps an existing yarn.lock authoritative, even with a pnpm pin" do
    with_app(package_json: {"packageManager" => "pnpm@9.15.9"}, yarn_lock: true, pnpm_lock: true) do |dir|
      expect(yarn_binaries(dir)).to eq(["yarn-1.22.22"])
    end

    with_app(yarn_lock: true) do |dir|
      expect(yarn_binaries(dir, webpacker: false)).to eq(["yarn-1.22.22"])
    end
  end

  it "preserves non-Webpacker and preinstalled-Yarn behavior" do
    with_app(package_json: {"packageManager" => "pnpm@9.15.9"}) do |dir|
      expect(yarn_binaries(dir, webpacker: false)).to eq([])
      expect(yarn_binaries(dir, yarn_preinstalled: true)).to eq([])
    end
  end

  it "loads selected pnpm projects from env-dir when process ENV is unset" do
    with_app do |dir|
      add_pnpm_project(dir, "engines/admin")

      with_pnpm_projects_in_env_dir("engines/admin") do
        expect(ENV).not_to have_key("RUBY_BUILDPACK_PNPM_PROJECTS")
        expect(yarn_binaries(dir)).to eq([])
      end
    end
  end

  it "fails closed for invalid pnpm projects loaded from env-dir" do
    with_app do |dir|
      with_pnpm_projects_in_env_dir("../outside") do
        expect(ENV).not_to have_key("RUBY_BUILDPACK_PNPM_PROJECTS")
        expect_invalid_pnpm_projects { yarn_binaries(dir) }
      end
    end
  end

  it "skips Webpacker-triggered Yarn for explicitly selected nested pnpm projects" do
    with_app do |dir|
      add_pnpm_project(dir, "engines/admin")
      add_pnpm_project(dir, "engines/applicants")

      with_pnpm_projects("engines/admin,engines/applicants") do
        expect(yarn_binaries(dir)).to eq([])
      end
    end
  end

  it "raises for mixed nested pnpm and Yarn projects" do
    with_app do |dir|
      add_pnpm_project(dir, "engines/admin")
      add_pnpm_project(dir, "engines/applicants", yarn_lock: true)

      with_pnpm_projects("engines/admin,engines/applicants") do
        expect_invalid_pnpm_projects { yarn_binaries(dir) }
      end
    end
  end

  it "raises for a missing selected root instead of falling back to the app-root pnpm heuristic" do
    with_app(package_json: {"packageManager" => "pnpm@9.15.9"}, pnpm_lock: true) do |dir|
      with_pnpm_projects("engines/missing") do
        expect_invalid_pnpm_projects { yarn_binaries(dir) }
      end
    end
  end

  it "raises when selected nested roots escape the app" do
    with_app do |dir|
      with_pnpm_projects("../outside") do
        expect_invalid_pnpm_projects { yarn_binaries(dir) }
      end

      Dir.mktmpdir do |outside|
        add_pnpm_project(outside, ".")
        Pathname(dir).join("engines").mkpath
        Pathname(dir).join("engines/admin").make_symlink(outside)

        with_pnpm_projects("engines/admin") do
          expect_invalid_pnpm_projects { yarn_binaries(dir) }
        end
      end
    end
  end
end
