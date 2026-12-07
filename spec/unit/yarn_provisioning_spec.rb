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
    example.run
  ensure
    ENV["UV_USE_IO_URING"] = original_uv_use_io_uring if original_uv_use_io_uring
    ENV.delete("UV_USE_IO_URING") unless original_uv_use_io_uring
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
end
