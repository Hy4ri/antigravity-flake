{
  writeShellApplication,
  coreutils,
  jq,
}:
# Shared Linux launcher helper that ensures Antigravity's built-in terminal
# sandbox (sbox) can see the Nix store, system binaries, TLS CA certs, and user
# profiles on NixOS / Nix systems.
#
# sbox builds a mount namespace containing FHS directories, workspace folders,
# and paths granted via read_file(...) / write_file(...) allow rules. Without
# read_file(...) rules covering /nix/store and profile paths, autoPatchelfHook-
# patched binaries fail before starting with:
#
#   sbox: exec /proc/self/exe: no such file or directory
#   sbox: installing certificate: localcert: no CA bundle found
#   remote error: run bash: exec: "bash": executable file not found in $PATH.
#
# See:
#   https://github.com/NixOS/nixpkgs/issues/593591
#   https://github.com/jacopone/antigravity-nix/issues/167
writeShellApplication {
  name = "antigravity-nix-sandbox-setup";
  runtimeInputs = [
    coreutils
    jq
  ];
  text = ''
    if [ -n "''${ANTIGRAVITY_SKIP_SANDBOX_SETUP:-}" ]; then
      exit 0
    fi

    label="antigravity"
    warn() {
      printf '%s: %s\n' "$label" "$*" >&2
    }

    setup_sandbox_rules() {
      local mode="''${1:-}"
      local rel_file jq_path jq_path_human

      case "$mode" in
        cli)
          label="agy"
          rel_file=".gemini/antigravity-cli/settings.json"
          jq_path='["permissions","allow"]'
          jq_path_human="permissions.allow"
          ;;
        hub)
          label="antigravity-app"
          rel_file=".gemini/config/config.json"
          jq_path='["userSettings","globalPermissionGrants","allow"]'
          jq_path_human="userSettings.globalPermissionGrants.allow"
          ;;
        *)
          warn "antigravity-nix-sandbox-setup: unknown target '$mode' (expected 'cli' or 'hub')"
          return 0
          ;;
      esac

      local home="''${HOME:-}"
      if [ -z "$home" ]; then
        return 0
      fi
      while [ "$home" != "/" ] && [ "''${home%/}" != "$home" ]; do
        home="''${home%/}"
      done

      local store_dir="${builtins.storeDir}"
      local -a paths=(
        "$store_dir"
        "/nix/var/nix/profiles"
        "/run/current-system"
        "/etc/static"
        "/etc/profiles"
        "$home/.nix-profile"
        "''${XDG_STATE_HOME:-$home/.local/state}/nix/profiles"
      )

      local -a rules=()
      local p
      for p in "''${paths[@]}"; do
        [ -e "$p" ] || continue
        case "$p" in
          [!/]* | *[\(\)]* | *[[:cntrl:]]*)
            warn "cannot write a read_file rule for $p: the terminal sandbox will not see it"
            continue
            ;;
        esac
        rules+=("read_file($p)")
      done

      if [ "''${#rules[@]}" -eq 0 ]; then
        return 0
      fi

      local file="$home/$rel_file"
      local failed="sandboxed commands may fail until $jq_path_human lists: ''${rules[*]}"

      local target
      target="$(readlink -m -- "$file" 2>/dev/null || printf '%s' "$file")"

      local input="/dev/null"
      if [ -e "$target" ] || [ -L "$target" ]; then
        if [ ! -f "$target" ]; then
          warn "$file is not a regular file; $failed"
          return 0
        fi
        if [ ! -r "$target" ]; then
          warn "cannot read $file; $failed"
          return 0
        fi
        input="$target"
      fi

      local updated
      if ! updated="$(
        jq -n --argjson path "$jq_path" --args '
          def norm: sub("/+$"; "") | if . == "" then "/" else . end;

          [inputs] as $docs
          | if ($docs | length) > 1 then error("more than one JSON value") else ($docs[0] // {}) end
          | if type != "object" then error("top-level JSON value is not an object") else . end
          | reduce range(0; ($path | length) - 1) as $i (
              .;
              getpath($path[0:($i + 1)]) as $v
              | if ($v == null or ($v | type) == "object") then .
                else error("expected object at " + ($path[0:($i + 1)] | join(".")))
                end
            )
          | (getpath($path) // []) as $have
          | if ($have | type) != "array" then
              error("expected array at " + ($path | join(".")))
            else . end
          | ([
              $have[]
              | strings
              | select(startswith("read_file(") and endswith(")"))
              | .[10:-1]
              | select(startswith("/"))
              | norm
            ]) as $covered
          | ([
              $ARGS.positional[]
              | . as $r
              | ($r | .[10:-1] | norm) as $p
              | select(
                  ($covered | any(. as $h | $h == "/" or $h == $p or ($p | startswith($h + "/"))))
                  | not
                )
            ]) as $missing
          | if ($missing | length) == 0 then
              empty
            else
              setpath($path; $have + $missing)
            end
        ' "''${rules[@]}" <"$input" 2>/dev/null
      )"; then
        warn "cannot read or parse $file; $failed"
        return 0
      fi

      if [ -z "$updated" ]; then
        return 0
      fi

      case "$target" in
        "$store_dir"/*)
          warn "$file links into the Nix store; $failed"
          return 0
          ;;
      esac

      if [ -e "$target" ] && [ ! -w "$target" ]; then
        warn "$file is read-only; $failed"
        return 0
      fi

      local dir tmp=""
      dir="$(dirname -- "$target")"
      if (umask 077 && mkdir -p -- "$dir") &&
        tmp="$(umask 077 && mktemp -- "$dir/.antigravity-sandbox.XXXXXX")" &&
        { [ ! -e "$target" ] || chmod --reference="$target" "$tmp" 2>/dev/null || true; } &&
        printf '%s\n' "$updated" >"$tmp" &&
        mv -fT -- "$tmp" "$target"; then
        warn "added read-only Nix sandbox rules to $file (required for the Linux terminal sandbox)"
      else
        [ -z "$tmp" ] || rm -f -- "$tmp"
        warn "cannot write $file; $failed"
      fi
    }

    setup_sandbox_rules "$@" || true
  '';
}
