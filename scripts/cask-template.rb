cask "meet-recorder" do
  version "VERSION_PLACEHOLDER"
  sha256 "DMG_SHA256_PLACEHOLDER"

  url "https://github.com/filnik/meet-recorder/releases/download/v#{version}/Meet-Recorder-#{version}.dmg"
  name "Meet Recorder"
  desc "Record Google Meet calls from the menu bar"
  homepage "https://github.com/filnik/meet-recorder"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Meet Recorder.app"
end
