class Clipir < Formula
  desc "Local, context-first assistant that remembers your work and drafts the next step"
  homepage "https://github.com/anonymous-org/ClipIR"
  license "Apache-2.0"

  # HEAD-only formula until the first tagged release.
  #
  # Setup:
  #   1. Create tap repo: gh repo create anonymous-org/homebrew-clipir --public
  #   2. Copy this file:  cp homebrew/Formula/clipir.rb <tap-repo>/Formula/
  #   3. Push & install:  brew tap anonymous-org/clipir
  #                       brew install --HEAD clipir
  #
  # To cut a stable release later:
  #   1. Tag:    git tag v0.1.0 && git push --tags
  #   2. SHA:    curl -sL https://github.com/anonymous-org/ClipIR/archive/refs/tags/v0.1.0.tar.gz | shasum -a 256
  #   3. Add:    url "https://github.com/.../v0.1.0.tar.gz"
  #              sha256 "<computed hash>"
  head "https://github.com/anonymous-org/ClipIR.git", branch: "main"

  depends_on "rust" => :build
  depends_on "python@3.12"
  depends_on "node" => :build
  depends_on xcode: ["14.0", :build]

  def install
    # Build Rust binaries
    system "cargo", "build", "--release", "-p", "clipir-daemon"
    system "cargo", "build", "--release", "-p", "clipir-cli"
    bin.install "target/release/clipir-daemon"
    bin.install "target/release/clipir"

    # Install worker Python package into a venv
    venv = libexec/"venv"
    system Formula["python@3.12"].opt_bin/"python3.12", "-m", "venv", venv
    system venv/"bin/pip", "install", "--quiet", "worker/"
    # Symlink the venv python so launchd plist can reference a stable path
    (libexec/"bin").mkpath
    ln_sf venv/"bin/python", libexec/"bin/python"

    # Build Chrome extension
    cd "extension" do
      system "npm", "install", "--production=false"
      system "npx", "webpack", "--mode", "production"
    end
    (libexec/"extension").install Dir["extension/dist/*"]
    (libexec/"extension").install "extension/manifest.json"

    # Build SwiftUI menu bar app (requires Xcode CLT)
    cd "app/ClipIRApp" do
      system "swift", "build", "-c", "release"
      # Wrap the binary in a minimal .app bundle for ~/Applications
      app_binary = ".build/release/ClipIRApp"
      if File.exist?(app_binary)
        (libexec/"ClipIR.app/Contents/MacOS").mkpath
        cp app_binary, libexec/"ClipIR.app/Contents/MacOS/ClipIR"
        if File.exist?("Sources/ClipIRApp/Info.plist")
          cp "Sources/ClipIRApp/Info.plist", libexec/"ClipIR.app/Contents/Info.plist"
        end
      end
    end

    # Install launchd plists
    (libexec/"launchd").install Dir["resources/launchd/*.plist"]

    # Install uninstaller
    (libexec/"scripts").install "scripts/uninstall.sh"
  end

  def post_install
    # Create data directories under user's Application Support.
    # LaunchAgents log to ~/Library/Application Support/clipir/logs/
    # so we create that path (not var/) for consistency.
    app_support = Pathname.new(Dir.home)/"Library/Application Support/clipir"
    (app_support/"logs").mkpath
    (app_support/"artifacts").mkpath

    # Install LaunchAgent plists to ~/Library/LaunchAgents/
    # (CLI `clipir start` uses launchctl load on this directory)
    la_dir = Pathname.new(Dir.home)/"Library/LaunchAgents"
    la_dir.mkpath

    (la_dir/"com.clipir.daemon.plist").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
          <key>Label</key>
          <string>com.clipir.daemon</string>
          <key>ProgramArguments</key>
          <array>
              <string>#{opt_bin}/clipir-daemon</string>
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>KeepAlive</key>
          <dict>
              <key>SuccessfulExit</key>
              <false/>
          </dict>
          <key>ThrottleInterval</key>
          <integer>10</integer>
          <key>ProcessType</key>
          <string>Background</string>
          <key>LowPriorityBackgroundIO</key>
          <true/>
          <key>StandardOutPath</key>
          <string>#{Dir.home}/Library/Application Support/clipir/logs/daemon.stdout.log</string>
          <key>StandardErrorPath</key>
          <string>#{Dir.home}/Library/Application Support/clipir/logs/daemon.stderr.log</string>
          <key>EnvironmentVariables</key>
          <dict>
              <key>RUST_LOG</key>
              <string>info</string>
          </dict>
      </dict>
      </plist>
    XML

    (la_dir/"com.clipir.worker.plist").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
          <key>Label</key>
          <string>com.clipir.worker</string>
          <key>ProgramArguments</key>
          <array>
              <string>#{libexec}/venv/bin/python</string>
              <string>-m</string>
              <string>clipir_worker</string>
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>KeepAlive</key>
          <dict>
              <key>SuccessfulExit</key>
              <false/>
          </dict>
          <key>ThrottleInterval</key>
          <integer>10</integer>
          <key>ProcessType</key>
          <string>Background</string>
          <key>LowPriorityBackgroundIO</key>
          <true/>
          <key>StandardOutPath</key>
          <string>#{Dir.home}/Library/Application Support/clipir/logs/worker.stdout.log</string>
          <key>StandardErrorPath</key>
          <string>#{Dir.home}/Library/Application Support/clipir/logs/worker.stderr.log</string>
          <key>WorkingDirectory</key>
          <string>#{libexec}</string>
      </dict>
      </plist>
    XML

    # Symlink menu bar app into ~/Applications if it was built
    app_src = libexec/"ClipIR.app"
    if app_src.exist?
      apps_dir = Pathname.new(Dir.home)/"Applications"
      apps_dir.mkpath
      # Symlink rather than copy so updates propagate
      ln_sf app_src, apps_dir/"ClipIR.app"
    end

    # Install native messaging host manifest
    nm_dir = Pathname.new(Dir.home)/"Library/Application Support/Google/Chrome/NativeMessagingHosts"
    nm_dir.mkpath
    (nm_dir/"com.clipir.host.json").write <<~JSON
      {
          "name": "com.clipir.host",
          "description": "ClipIR native messaging host",
          "path": "#{opt_bin}/clipir-daemon",
          "type": "stdio",
          "args": ["--native-messaging"],
          "allowed_origins": [
              "chrome-extension://knldjmfmopnpolahpmmgbagdohdnhkik/"
          ]
      }
    JSON
  end

  def caveats
    <<~EOS
      After installation, run:
        clipir doctor

      To start both daemon and worker:
        clipir start

      Note: `brew services start clipir` only manages the daemon.
      Use `clipir start` to launch both daemon and worker together.

      You will need to grant:
        1. Accessibility permission in System Settings > Privacy & Security
        2. Screen Recording permission in System Settings > Privacy & Security

      To load the Chrome extension:
        1. Open chrome://extensions
        2. Enable Developer Mode
        3. Click "Load unpacked" and select: #{libexec}/extension/

      The ClipIR menu bar app is installed at:
        #{libexec}/ClipIR.app
      A symlink is created in ~/Applications.

      The Chrome extension is pre-built during installation.
      To rebuild from source, clone the repo and run:
        cd ClipIR/extension && npm install && npm run build
    EOS
  end

  service do
    run [opt_bin/"clipir-daemon"]
    keep_alive crashed: true
    # Log to ~/Library/Application Support/clipir/logs/ — same
    # location used by the LaunchAgent plists for consistency.
    log_path Pathname.new(Dir.home)/"Library/Application Support/clipir/logs/daemon.log"
    error_log_path Pathname.new(Dir.home)/"Library/Application Support/clipir/logs/daemon.error.log"
  end
end
