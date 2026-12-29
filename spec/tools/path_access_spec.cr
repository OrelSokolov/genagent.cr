require "../spec_helper"

describe GenAgent::Tools::PathAccess do
  describe ".canonicalize" do
    it "resolves a relative path against cwd" do
      GenAgent::Tools::PathAccess.canonicalize("foo/bar", "/work").should eq("/work/foo/bar")
    end

    it "normalizes .. and . segments lexically" do
      GenAgent::Tools::PathAccess.canonicalize("foo/../bar", "/work").should eq("/work/bar")
      GenAgent::Tools::PathAccess.canonicalize("foo/./bar", "/work").should eq("/work/foo/bar")
      GenAgent::Tools::PathAccess.canonicalize("/work/foo/../bar", "/other").should eq("/work/bar")
    end

    it "rejects empty paths" do
      err = expect_raises(GenAgent::Tools::PathAccess::AccessError, "Path cannot be empty") do
        GenAgent::Tools::PathAccess.canonicalize("", "/work")
      end
      err.code.should eq("PATH_INVALID")
    end

    it "does not let a sibling prefix fake workspace membership" do
      c = GenAgent::Tools::PathAccess.canonicalize("/workspace-evil/x", "/workspace")
      c.should eq("/workspace-evil/x")
      GenAgent::Tools::PathAccess.within_directory?(c, "/workspace").should be_false
    end
  end

  describe ".within_directory?" do
    it "accepts the base itself" do
      GenAgent::Tools::PathAccess.within_directory?("/work", "/work").should be_true
      GenAgent::Tools::PathAccess.within_directory?("/work/", "/work").should be_true
    end

    it "accepts a descendant" do
      GenAgent::Tools::PathAccess.within_directory?("/work/foo/bar", "/work").should be_true
    end

    it "rejects a sibling-prefix path" do
      GenAgent::Tools::PathAccess.within_directory?("/workspace-evil", "/workspace").should be_false
      GenAgent::Tools::PathAccess.within_directory?("/work-other", "/work").should be_false
    end
  end

  # The Windows helpers below are pure string functions compiled on every
  # host (they are what the `win32` branches in `resolve` /
  # `within_directory?` delegate to), so the Windows path handling is
  # verifiable from a POSIX host. Mirrors the failure mode seen on
  # Windows: `File::SEPARATOR` is `'/'` on all platforms in Crystal, while
  # canonical Windows paths use `\` and compare case-insensitively.
  describe "windows path forms" do
    pa = GenAgent::Tools::PathAccess

    describe ".windows_absolute_path?" do
      it "accepts drive-absolute, drive-slash, UNC and rooted forms" do
        ["C:\\Users\\orelc\\genagent\\Rakefile", "C:/Users/orelc/genagent/Rakefile",
         "c:\\f", "d:/f", "\\\\server\\share\\f", "\\Users\\x\\f", "/Users/x/f"].each do |p|
          pa.windows_absolute_path?(p).should be_true
        end
      end

      it "rejects relative and drive-relative forms" do
        ["Rakefile", "src/main.cr", "../secret.txt", "C:foo\\bar", "~", ""].each do |p|
          pa.windows_absolute_path?(p).should be_false
        end
      end
    end

    it ".windows_comparison_form folds case and separators" do
      pa.windows_comparison_form("C:/Users/ORELC/genagent/Rakefile")
        .should eq("c:\\users\\orelc\\genagent\\rakefile")
    end

    it "within_directory? matches across separator and case differences (windows core)" do
      within = ->(c : String, b : String) {
        pa.within_directory?(
          pa.windows_comparison_form(c),
          pa.windows_comparison_form(b),
          '\\')
      }
      within.call("C:\\Users\\orelc\\genagent\\Rakefile", "C:/Users/orelc/genagent").should be_true
      within.call("c:\\users\\ORELC\\genagent\\src\\main.cr", "C:\\Users\\orelc\\genagent").should be_true
      within.call("C:\\Users\\orelc\\genagent", "C:/Users/orelc/genagent").should be_true
      within.call("C:\\Users\\orelc\\genagent-evil\\x", "C:/Users/orelc/genagent").should be_false
      within.call("C:\\Users\\orelc", "C:/Users/orelc/genagent").should be_false
    end
  end

  describe ".resolve" do
    it "returns the canonical path for an inside-workspace relative file" do
      GenAgent::Tools::PathAccess.resolve("src/main.cr", "/work", GenAgent::Tools::PathAccess::Mode::Write)
        .should eq("/work/src/main.cr")
    end

    it "returns the canonical path for an outside-workspace absolute file" do
      GenAgent::Tools::PathAccess.resolve("/etc/hosts", "/work", GenAgent::Tools::PathAccess::Mode::Read)
        .should eq("/etc/hosts")
    end

    it "raises PATH_SENSITIVE for a blocked file (delegates to Sensitive)" do
      err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /sensitive-file pattern/) do
        GenAgent::Tools::PathAccess.resolve(".env", "/work", GenAgent::Tools::PathAccess::Mode::Read)
      end
      err.code.should eq("PATH_SENSITIVE")
      err.raw_path.should eq(".env")
      err.canonical_path.should eq("/work/.env")
    end

    it "raises PATH_SENSITIVE for SSH keys and credentials" do
      ["id_rsa", "id_ed25519", "credentials", ".env.production"].each do |name|
        err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /sensitive-file pattern/) do
          GenAgent::Tools::PathAccess.resolve(name, "/work", GenAgent::Tools::PathAccess::Mode::Read)
        end
        err.code.should eq("PATH_SENSITIVE")
      end
    end

    it "raises PATH_OUTSIDE_WORKSPACE for a relative path that escapes" do
      err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /not an absolute path/) do
        GenAgent::Tools::PathAccess.resolve("../secret.txt", "/work", GenAgent::Tools::PathAccess::Mode::Read)
      end
      err.code.should eq("PATH_OUTSIDE_WORKSPACE")
      err.raw_path.should eq("../secret.txt")
      err.canonical_path.should eq("/secret.txt")
    end

    it "allows an outside-workspace path when explicitly absolute" do
      GenAgent::Tools::PathAccess.resolve("/etc/hosts", "/work", GenAgent::Tools::PathAccess::Mode::Write)
        .should eq("/etc/hosts")
    end

    it "skips the sensitive check when check_sensitive is false" do
      GenAgent::Tools::PathAccess.resolve(".env", "/work", GenAgent::Tools::PathAccess::Mode::Read,
        check_sensitive: false).should eq("/work/.env")
    end

    it "words the error per mode" do
      write_err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /write or edit a file/) do
        GenAgent::Tools::PathAccess.resolve("../s", "/work", GenAgent::Tools::PathAccess::Mode::Write)
      end
      search_err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /search/) do
        GenAgent::Tools::PathAccess.resolve("../s", "/work", GenAgent::Tools::PathAccess::Mode::Search)
      end
      read_err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /read a file/) do
        GenAgent::Tools::PathAccess.resolve("../s", "/work", GenAgent::Tools::PathAccess::Mode::Read)
      end
      {write_err, search_err, read_err}.each { |e| e.code.should eq("PATH_OUTSIDE_WORKSPACE") }
    end

    it "defaults mode to Write" do
      # Same message wording as an explicit Mode::Write — confirms default.
      err = expect_raises(GenAgent::Tools::PathAccess::AccessError, /write or edit a file/) do
        GenAgent::Tools::PathAccess.resolve("../s", "/work")
      end
      err.code.should eq("PATH_OUTSIDE_WORKSPACE")
    end
  end
end
