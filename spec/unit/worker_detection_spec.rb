require "spec_helper"
require "tmpdir"
require "language_pack/rails8"

describe "Rails default worker detection" do
  let(:flag) { "RUBY_BUILDPACK_SKIP_JOBS_WORK_DETECTION" }
  let(:pack) do
    Class.new(LanguagePack::Rails8) do
      def initialize
        @environment_name = "production"
        @cache = LanguagePack::Cache.new(nil)
        @bundler = LanguagePack::Helpers::BundlerWrapper.allocate
        def @bundler.specs = {"railties" => Gem::Version.new("8.1")}
      end
    end.new
  end

  around do |example|
    original = ENV.delete(flag)
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  ensure
    ENV[flag] = original
  end

  it "still advertises jobs:work by default when the task exists" do
    File.write("Rakefile", 'task "jobs:work"')
    expect(pack.default_process_types.fetch("worker")).to eq("bundle exec rake jobs:work")
  end

  it "skips Rake for release metadata but still runs cold asset compilation when the flag is present" do
    ENV[flag] = ""
    File.write("Rakefile", 'abort "unexpected task discovery"')
    expect(pack.default_process_types.keys).to contain_exactly("web", "console", "rake")

    File.write("Rakefile", 'task("assets:precompile") { File.write("compiled", "ok") }')
    pack.send(:run_assets_precompile_rake_task)
    expect(File.read("compiled")).to eq("ok")
  end
end
