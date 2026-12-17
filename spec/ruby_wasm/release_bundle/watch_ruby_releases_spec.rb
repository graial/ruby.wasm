# frozen_string_literal: true

require "yaml"

# Q3 of the Ruby 4.0 grilling: the listener proposes, and never cuts or
# publishes. ADR-0030: it names no particular platform's target.
RSpec.describe "the Ruby release listener" do
  root = File.expand_path("../../..", __dir__)
  path = File.join(root, ".github/workflows/watch-ruby-releases.yml")
  text = File.read(path)
  workflow = YAML.safe_load_file(path, aliases: true)
  job = workflow.fetch("jobs").fetch("watch")

  it "runs weekly and by hand" do
    on = workflow.fetch(true)
    expect(on.fetch("schedule").length).to eq(1)
    expect(on).to have_key("workflow_dispatch")
  end

  it "grants nothing at the top and only what proposing needs to its one job" do
    expect(workflow["permissions"]).to eq({})
    expect(job["permissions"]).to eq(
      "contents" => "write", "pull-requests" => "write", "issues" => "write", "actions" => "write"
    )
  end

  it "only ever starts Rehearsals: no publish input, no reference fixture" do
    expect(text).not_to match(/publish=|-f publish/)
    expect(text).to include("-f reference=none")
    expect(text).not_to include("secrets.")
  end

  it "reads and proposes against the one branch Builds come from" do
    expect(job["env"]["SOURCE_BRANCH"]).to eq("cut").or eq("release")
    checkout = job["steps"].find { |s| s.dig("with", "path") == "source" }
    expect(checkout.dig("with", "ref")).to eq("${{ env.SOURCE_BRANCH }}")
    expect(text).to include("check source/lib/ruby_wasm/cli.rb", '--base "$SOURCE_BRANCH"')
  end

  it "names no particular platform's target" do
    expect(text).not_to match(/icp|canister|internet computer/i)
    expect(File.read(File.join(root, "bin/check-ruby-releases"))).not_to match(/icp|canister|internet computer/i)
    expect(File.read(File.join(root, "lib/ruby_wasm/release_bundle/ruby_releases.rb"))).not_to match(/icp|canister|internet computer/i)
  end
end
