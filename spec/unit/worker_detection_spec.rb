require "spec_helper"
require "tmpdir"
require "language_pack/rails8"

describe "Rails default worker detection" do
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
    original = ENV.delete("RUBY_BUILDPACK_SKIP_JOBS_WORK_DETECTION")
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  ensure
    ENV["RUBY_BUILDPACK_SKIP_JOBS_WORK_DETECTION"] = original
  end

  it "still advertises jobs:work by default when the task exists" do
    File.write("Rakefile", 'task "jobs:work"')
    expect(pack.default_process_types.fetch("worker")).to eq("bundle exec rake jobs:work")
  end

  it "does not load the Rakefile for process types when opted out" do
    ENV["RUBY_BUILDPACK_SKIP_JOBS_WORK_DETECTION"] = "1"
    File.write("Rakefile", 'abort "unexpected task discovery"')
    expect(pack.default_process_types.keys).to contain_exactly("web", "console", "rake")
  end

  it "still discovers and runs assets:precompile on a cold build when opted out" do
    ENV["RUBY_BUILDPACK_SKIP_JOBS_WORK_DETECTION"] = "1"
    File.write("Rakefile", 'task("assets:precompile") { File.write("compiled", "ok") }')
    pack.send(:run_assets_precompile_rake_task)
    expect(File.read("compiled")).to eq("ok")
  end
end
