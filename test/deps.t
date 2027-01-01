#!/bin/sh
# test/deps.t - `setup.sh deps` and the deps half of `check` (shared-notes
# _install-placement.md "setup.sh deps"). A provisioner reads exit 2 from an
# unknown verb as "not adopted" and any other failure as a broken package, so
# the usage exit is pinned here too; so is the skip helper naming the package
# from the list.
set -eu
. "$(dirname "$0")/harness_lib"
harness_init deps
S=$HERE/setup.sh
. "$HERE/lib/deps_lib"
# A scratch install, as setup.t builds one: nothing reaches the live payload.
mkdir -p "$T/home"
run() {
  env HOME="$T/home" PREFIX="$T" XDG_BIN_HOME="$T/bin" \
    XDG_DATA_HOME="$T/share" XDG_CONFIG_HOME="$T/config" \
    XDG_STATE_HOME="$T/state" NO_COLOR=1 \
    sh "$S" "$@"
}

# --- deps: the validated list, no option, and the usage exit ---------------
_o=$(run deps) || fail "setup.sh deps failed"
[ "$_o" = "$(deps_lines < "$HERE/share/deps")" ] \
  || fail "deps did not print the validated share/deps"
[ -n "$_o" ] || fail "deps printed nothing"
_rc=0; run deps --system >/dev/null 2>&1 || _rc=$?
[ "$_rc" = 1 ] || fail "deps took an option (exit $_rc)"
_rc=0; run no-such-verb >/dev/null 2>&1 || _rc=$?
[ "$_rc" = 2 ] || fail "an unknown verb exited $_rc, not the usage exit 2"

# --- check: runtime missing FAILs, test missing WARNs, optional unprobed ----
L=$T/list
printf 'runtime cmd sh dash\nruntime cmd no-such-r pkg-r\n' > "$L"
printf 'test cmd no-such-t pkg-t\noptional cmd no-such-o pkg-o\n' >> "$L"
_o=$(VALET_KEY_DEPS_LIST=$L run check 2>&1) || :
case $_o in *"[FAIL] missing runtime dep: cmd no-such-r (install pkg-r)"*) ;;
  *) fail "a missing runtime dep was not a FAIL naming pkg-r: $_o" ;; esac
case $_o in *"[WARN] missing test dep: cmd no-such-t (install pkg-t)"*) ;;
  *) fail "a missing test dep was not a WARN naming pkg-t: $_o" ;; esac
case $_o in *no-such-o*) fail "an optional dep was probed: $_o" ;; esac
printf 'runtime deb x y\n' > "$L"
_o=$(VALET_KEY_DEPS_LIST=$L run check 2>&1) || :
case $_o in *"unknown kind 'deb'"*"[FAIL] list is malformed"*) ;;
  *) fail "a malformed list was not named: $_o" ;; esac

# --- the VERDICT, against a clean install ----------------------------------
# A clean scratch install passes its check, and a runtime miss alone must
# turn it red: an exit asserted on a broken install says nothing.
run install >/dev/null 2>&1 || fail "scratch install failed"
printf 'runtime cmd sh dash\ntest cmd no-such-t pkg-t\n' > "$L"
_rc=0; VALET_KEY_DEPS_LIST=$L run check >"$T/c" 2>&1 || _rc=$?
[ "$_rc" = 0 ] || fail "a clean install with its deps present failed:
$(cat "$T/c")"
grep -q '\[OK\]   1 runtime and test deps present; 0 optional' "$T/c" \
  || fail "a good list was not counted: $(cat "$T/c")"
printf 'runtime cmd no-such-r pkg-r\n' > "$L"
_rc=0; VALET_KEY_DEPS_LIST=$L run check >/dev/null 2>&1 || _rc=$?
[ "$_rc" != 0 ] || fail "a runtime miss did not fail an otherwise clean check"

# --- dep_have: present, missing naming its package, undeclared --------------
printf 'test cmd sh dash\ntest cmd no-such-h pkg-h\n' > "$L"
VALET_KEY_DEPS_LIST=$L dep_have cmd sh || fail "dep_have missed a present dep"
_o=$(VALET_KEY_DEPS_LIST=$L dep_have cmd no-such-h || echo "rc=$?")
case $_o in *"needs cmd no-such-h (install pkg-h)"*rc=1) ;;
  *) fail "dep_have did not name the missing dep's package: $_o" ;; esac
_o=$(VALET_KEY_DEPS_LIST=$L dep_have cmd undeclared-z 2>&1) || :
case $_o in *"does not declare it"*) ;;
  *) fail "dep_have accepted an undeclared dep: $_o" ;; esac


# --- deps install, and install's deps hook (deps_install, deps_ensure) ------
# One runtime dep, a file a stub apt-get creates; sudo and apt only log.
mkdir -p "$T/dstub"
# shellcheck disable=SC2016  # stub bodies: they expand when the stub runs
printf '%s\n' '#!/bin/sh' 'echo "apt-get $*" >> "$DLOG"' 'shift' \
  'for p; do : > "$DHAVE-${p#pkg-}"; done' > "$T/dstub/apt-get"
# shellcheck disable=SC2016  # stub bodies: they expand when the stub runs
printf '%s\n' '#!/bin/sh' 'echo "sudo $*" >> "$DLOG"' 'exec "$@"' \
  > "$T/dstub/sudo"
chmod +x "$T/dstub/apt-get" "$T/dstub/sudo"
DLOG=$T/dlog DHAVE=$T/dhave
export DLOG DHAVE
printf 'runtime file %s-a pkg-a\n' "$DHAVE" > "$T/dlist"
# The family is this fixture's, never the host's: on a Fedora or Arch box
# the host's os-release would take dnf or pacman, and no apt-get would run.
printf 'ID=ubuntu\n' > "$T/os-release"
DEPS_OS_RELEASE=$T/os-release
export DEPS_OS_RELEASE
di() {   # the setup.sh, the stubs first on PATH and the list a seam
  ( PATH="$T/dstub:$PATH"; VALET_KEY_DEPS_LIST="$T/dlist"
    export PATH VALET_KEY_DEPS_LIST
    run "$@" )
}
_rc=0; di deps install bogus >/dev/null 2>&1 || _rc=$?
[ "$_rc" = 1 ] || fail "deps install took a bad scope (exit $_rc)"
rm -f "$DLOG" "$DHAVE-a"
di deps install > "$T/di.out" 2>&1 \
  || fail "deps install failed: $(cat "$T/di.out")"
[ -e "$DHAVE-a" ] || fail "deps install did not install the missing dep"
grep -qx 'sudo apt-get install pkg-a' "$DLOG" \
  || fail "deps install was not one sudo apt-get: $(cat "$DLOG")"
grep -q 'needs root' "$T/di.out" \
  || fail "deps install did not say root is needed: $(cat "$T/di.out")"
rm -f "$DLOG" "$DHAVE-a"
_o=$(di install 2>&1) \
  && fail "an install off a terminal with a dep missing passed: $_o"
case $_o in *'deps install (it needs root'*) ;;
  *) fail "the failed install did not name the command: $_o" ;; esac
[ ! -e "$DLOG" ] || fail "an install off a terminal ran apt"
_o=$(DEPS_INTEGRATOR=drydock di install 2>&1) \
  || fail "under an integrator, a missing dep failed the install: $_o"
case $_o in *'WARNING: missing runtime dep'*) ;;
  *) fail "under an integrator, the miss was not named: $_o" ;; esac
pass "verb, usage exit, check, clean-install verdict, skip helper"
