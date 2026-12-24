#!/bin/bash
# The package in Chimera's own window (run headless: it needs no display),
# which the headless runner cannot show:
#  - the test program (tests/make-testprog.py) runs in the window with no
#    boot ROM and leaves the work memory the headless runner leaves at the
#    same frame, with two buttons pressed, at the Game Boy's picture size
#    (160x144);
#  - the keys the package ships become Chimera's keys for the controls
#    (the Qt window only: its Lua can dump the effective bindings, CSX's
#    cannot, so there the leg is skipped and says why);
#  - without its boot ROM a project that needs one is not opened, and the
#    file is named;
#  - two Game Boys linked run in the window side by side and leave the
#    headless runner's memory, and the New Project window's question of
#    which console each linked Game Boy is gets the core's answer (on
#    CSX that leg skips: its chimera-run --suggest takes a single game
#    file, not a project; the gate's link:suggest asks run-native);
#  - the trace in the window: CSX's Lua trace library (1.8.1+) opens the
#    Trace Logger, starts it and logs to a file; the log is the harness
#    runner's trace of the same frames word for word (the window writes
#    the tab between its two columns as two spaces). The Qt window's
#    Lua has no trace library, so there the leg is skipped and says why;
#  - a game of yours (tests/games-local/, the first .gbc) runs with the Game
#    Boy Color's boot ROM from Chimera's firmware (tests/roms-local/
#    cgb_boot.bin) and leaves the headless runner's memory.
#
# Two frontends are driven, by what the checkout has: the Qt window
# (build/meson-linux/source/ui/chimera, as before) or CSX
# (build/Chimera.exe under mono, with an Xvfb when no display answers).
# Projects are made the way each frontend reads them: the Qt window
# takes the zip make-project.py writes; CSX takes the plain project
# chimera-run --new-project writes (its GUI loader reads no other).
#
# Usage: tests/run-frontend.sh --chimera-root <chimera checkout> [--frames N] [--keep]
#   --keep   leave the work folder (logs, configurations, projects) and say where it is
# Needs: Chimera built with its window (chimera --headless, or CSX's
# Chimera.exe with mono), and the package installed in that checkout
# (waterbox/build-package.sh -r <chimera>).
set -u

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
wb="$root/waterbox"
frames=300
chimera_root=""
keep=""
while [ $# -gt 0 ]; do
	case "$1" in
		--keep) keep=1 ;;
		--chimera-root) chimera_root="$2"; shift ;;
		--frames) frames="$2"; shift ;;
		-*) echo "unknown option: $1" >&2; exit 2 ;;
		*) break ;;
	esac
	shift
done
[ -n "$chimera_root" ] && [ -d "$chimera_root" ] || { echo "say where Chimera is: --chimera-root <chimera checkout>" >&2; exit 2; }
chimera_root="$(cd "$chimera_root" && pwd)"

qt_exe="$chimera_root/build/meson-linux/source/ui/chimera"
csx_exe="$chimera_root/build/Chimera.exe"
if [ -x "$qt_exe" ]; then
	frontend=qt
elif [ -f "$csx_exe" ] && command -v mono >/dev/null; then
	frontend=csx
else
	echo "Chimera's window is not built: neither $qt_exe nor $csx_exe (with mono)" >&2
	exit 1
fi
package="$chimera_root/build/Cores/gambatte.chimeraCore"
runwbx="$root/build/meson-native/run-wbx"
nativebin="$root/build/meson-native/run-native"
core="$root/build/meson-guest/core.wbx"
runner="$chimera_root/build/meson-linux/chimera-run"
[ -f "$package" ] || { echo "the package is not installed: $package (run waterbox/build-package.sh -r $chimera_root)" >&2; exit 1; }
[ -x "$runwbx" ] && [ -x "$nativebin" ] && [ -f "$core" ] || { echo "the sandbox build is not there: $runwbx, $nativebin, $core" >&2; exit 1; }
[ -x "$runner" ] || { echo "Chimera's headless runner is not built: $runner" >&2; exit 1; }

work="$(mktemp -d)"
xvfb_pid=""
cleanup() {
	[ -n "$xvfb_pid" ] && kill "$xvfb_pid" 2>/dev/null
	if [ -n "$keep" ]; then echo "work folder kept: $work"; else rm -rf "$work"; fi
}
trap cleanup EXIT

if [ "$frontend" = qt ]; then
	# run-wbx finds miniBox's host library in Chimera's build/dll
	export LD_LIBRARY_PATH="$chimera_root/build/dll${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
	# Chimera's window, run headless: the cores installed in the checkout, its
	# settings, cache and recovery files the run's own, and nothing carried over
	# from a Chimera installed on this machine
	export ALSOFT_DRIVERS=null CHIMERA_CORES_DIR="$chimera_root/build/Cores" CHIMERA_QT_CACHE="$work/qt-cache" CHIMERA_QT_RECOVERY="$work/qt-recovery" \
		CHIMERA_QT_HASHES="$work/qt-file-hashes.txt" CHIMERA_QT_CHIMERA_SETTINGS="$work/no-chimera-config.ini"
	base_cfg="$work/settings.base.json"
	python3 "$here/settings-config.py" "$base_cfg" '{}'
else
	# CSX under mono, as its own witness runs it (tests/synth/run-witness.sh):
	# its libraries beside it, no crash dumps, a display that answers (an
	# Xvfb when there is none, e.g. a WSL session whose DISPLAY goes nowhere),
	# and its per-user data in the run's own folder.
	export LD_LIBRARY_PATH="$chimera_root/build/dll:$chimera_root/build:/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
	export MONO_CRASH_NOFILE=1 MONO_WINFORMS_XIM_STYLE=disabled ALSOFT_DRIVERS=null
	export XDG_DATA_HOME="$work/data-home"
	if [ -n "${DISPLAY:-}" ] && command -v xdpyinfo >/dev/null && ! timeout 5 xdpyinfo >/dev/null 2>&1; then
		echo "DISPLAY=$DISPLAY does not answer; starting an Xvfb instead" >&2
		unset DISPLAY
	fi
	if [ -z "${DISPLAY:-}" ]; then
		command -v Xvfb >/dev/null || { echo "Xvfb not found (apt install xvfb)" >&2; exit 1; }
		for n in 90 91 92 93 94; do
			if [ ! -e "/tmp/.X11-unix/X$n" ]; then
				Xvfb ":$n" -screen 0 640x480x24 -nolisten tcp & xvfb_pid=$!
				export DISPLAY=":$n"; break
			fi
		done
		sleep 1
	fi
	base_cfg="$work/config.ini"
fi

ok=0
failed=0
skipped=0
report() {
	printf '%-16s %-5s %s\n' "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok + 1)) ;; SKIP) skipped=$((skipped + 1)) ;; *) failed=$((failed + 1)) ;; esac
}

# launch_window <config> <project or ""> <lua> <job> <logfile>
# The window, headless, in whichever frontend this checkout has.
launch_window() {
	local cfg="$1" proj="$2" lua="$3" job="$4" logf="$5"
	local pargs=()
	[ -n "$proj" ] && pargs+=("--project=$proj")
	if [ "$frontend" = qt ]; then
		( cd "$chimera_root" && MINIHAWK_JOB="$job" timeout 900 "$qt_exe" --headless \
			"--config=$cfg" "${pargs[@]}" "--lua=$lua" ) >> "$logf" 2>&1
	else
		( cd "$chimera_root" && MINIHAWK_JOB="$job" timeout 900 mono "$csx_exe" --headless \
			"--config=$cfg" "${pargs[@]}" "--lua=$lua" ) >> "$logf" 2>&1
	fi
}

# A CSX settings file of its own for one leg (a copy of the bootstrapped
# base, so one leg's choices do not leak into the next), as the witness
# copies its config per run.
csx_cfg() { # <tag> -> path
	cp "$base_cfg" "$work/config.$1.ini"
	echo "$work/config.$1.ini"
}

if [ "$frontend" = csx ]; then
	# Bootstrap the base settings once: CSX writes its defaults to the
	# --config path on a run that only exits (tests/frontend-exit.lua).
	launch_window "$base_cfg" "" "$here/frontend-exit.lua" "$work/job.bootstrap.txt" "$work/bootstrap.log"
	[ -f "$base_cfg" ] || { echo "CSX did not write a base config (see $work/bootstrap.log)" >&2; exit 1; }
fi

# make_project <tag> <frames> <game> [<setting>=<value> | press=... | firmware=<id>=<file>]...
# A project with the game beside it, where Chimera looks, and a movie of
# that many frames over the controls. The Qt window takes the zip
# make-project.py writes; CSX takes the plain project chimera-run
# --new-project writes from a movie text file (tests/movie-txt.py).
make_project() {
	local tag="$1" nframes="$2" gamefile="$3"; shift 3
	local dir="$work/$tag"
	mkdir -p "$dir"
	cp "$gamefile" "$dir/"
	if [ "$frontend" = qt ]; then
		python3 "$here/make-project.py" "$package" "$dir/$tag.chimeraProject" "$nframes" "panel=$work/panel.out" "$@" \
			-- "game=$dir/$(basename "$gamefile")" > "$work/$tag.log" 2>&1
	else
		local settings_args=() presses=() fw_args=() settings_json movie="$dir/$tag.movie.txt" o
		for o in "$@"; do
			case "$o" in
				press=*) presses+=("$o") ;;
				firmware=*) fw_args+=("--firmware" "${o#firmware=}") ;;
				*=*) settings_args+=("$o") ;;
			esac
		done
		settings_json="$(python3 -c 'import json, sys
d = {}
for a in sys.argv[1:]:
    k, v = a.split("=", 1)
    try:
        d[k] = json.loads(v)
    except Exception:
        d[k] = v
print(json.dumps(d))' "${settings_args[@]}")"
		python3 "$here/movie-txt.py" "$work/panel.out" "$nframes" "$movie" "${presses[@]}" > "$work/$tag.log" 2>&1 || return 1
		"$runner" --new-project "$dir/$tag.chimeraProject" "$package" "$dir/$(basename "$gamefile")" "$movie" \
			--settings "$settings_json" "${fw_args[@]}" >> "$work/$tag.log" 2>&1
	fi
}
# run_frontend <tag> <configuration> <frames> <domain or "">: the project in the window
run_frontend() {
	local tag="$1" cfg="$2" nframes="$3" domain="$4" job="$work/job.$1.txt"
	{
		echo "frames=$nframes"
		echo "out=$work/$tag.ram.bin"
		echo "meta=$work/$tag.meta.txt"
		echo "shot="
		echo "domain=$domain"
	} > "$job"
	if [ "$frontend" = csx ] && [ "$cfg" != "$work/config.$tag.ini" ]; then
		# a copy of the caller's config for this leg alone, so the run's
		# own writes (remembered firmware, paths) do not leak onwards
		cp "$cfg" "$work/config.$tag.ini"; cfg="$work/config.$tag.ini"
	fi
	launch_window "$cfg" "$work/$tag/$tag.chimeraProject" "$here/frontend-ram.lua" "$job" "$work/$tag.log"
	[ -f "$work/$tag.meta.txt" ] && grep -q "^status=OK" "$work/$tag.meta.txt"
}
value() { sed -n "s/^$2=//p" "$work/$1.meta.txt" 2>/dev/null; }

# ---- the test program: needs no file of anyone's
r() { python3 "$here/results.py" "$1" "$2" 2> /dev/null; }
mkdir -p "$work/progs" "$work/probe"
python3 "$here/make-testprog.py" "$work/progs/testprog.gb"
cp "$work/progs/testprog.gb" "$work/probe/"
printf '{"game":["testprog.gb"]}' > "$work/probe/slots"; printf '{"bootRom":"off"}' > "$work/probe/settings"
"$runwbx" "$core" "$work/probe" --frames 1 --list-panel > "$work/panel.out" 2> /dev/null
# the movie is longer than the run: a window whose movie ends stops there;
# P1 A is held from frame 100 (row 99) to the end, and P1 Down from 150
make_project tt $((frames + 100)) "$work/progs/testprog.gb" bootRom=off "press=P1 A:99:$frames" "press=P1 Down:149:$frames"
"$runner" --project "$work/tt/tt.chimeraProject" "$package" --files "$work/tt" --frames "$frames" \
	--dump "WRAM=$work/engine.ram.bin" > "$work/engine.log" 2>&1
seen="$(r "$work/engine.ram.bin" padSeen)"
if ! run_frontend tt "$base_cfg" "$frames" "WRAM"; then
	report "window:program" FAIL "Chimera did not finish the run: $(value tt detail) $(tail -2 "$work/tt.log" | tr '\n' ' ' | cut -c1-200)"
elif [ "$(value tt frames)" != "$frames" ] || [ "$(value tt width)" != 160 ] || [ "$(value tt height)" != 144 ]; then
	report "window:program" FAIL "frames $(value tt frames) of $frames, picture $(value tt width)x$(value tt height) and not 160x144"
elif [ -s "$work/engine.ram.bin" ] && cmp -s "$work/engine.ram.bin" "$work/tt.ram.bin" && [ "$seen" = 129 ]; then
	report "window:program" PASS "the test program ran $frames frames in Chimera's window ($frontend), 160x144, with P1 A held from frame 100 and P1 Down from 150 (the program saw $seen: Down and A); its work memory ($(wc -c < "$work/tt.ram.bin") bytes) is what the headless runner leaves"
else
	report "window:program" FAIL "the memory differs from the headless runner's (or one of the two is missing), or P1 A and Down did not reach the program ($seen)"
fi

# the keys the package ships are the machine's when nobody changed them (the
# window keeps only the keys a person changed; fresh settings have none).
# Dumping them is the Qt window's Lua (chimera.controls.effective); CSX's
# Lua has no such table (verified: chimera is nil there), so skip there.
if [ "$frontend" = csx ]; then
	report "window:keys" SKIP "CSX's Lua has no chimera.controls dump (that table is the Qt window's); the bindings are checked by the gate's package legs instead"
else
	mkdir -p "$work/keys"; cp "$work/tt/testprog.gb" "$work/keys/"; python3 -c 'import json, sys, zipfile; z = zipfile.ZipFile(sys.argv[1]); d = json.loads(z.read("project.json")); d["id"] = sys.argv[3]; o = zipfile.ZipFile(sys.argv[2], "w", zipfile.ZIP_DEFLATED); o.writestr("project.json", json.dumps(d, indent="\t")); [o.writestr(n, z.read(n)) for n in z.namelist() if n != "project.json"]; o.close()' "$work/tt/tt.chimeraProject" "$work/keys/keys.chimeraProject" gambatte-test-keys
	printf 'out=%s/keys.controls.json\nmeta=%s/keys.meta.txt\n' "$work" "$work" > "$work/job.keys.txt"
	launch_window "$work/settings.keys.json" "$work/keys/keys.chimeraProject" "$here/dump-controls.lua" "$work/job.keys.txt" "$work/keys.log"
	if [ -f "$work/keys.meta.txt" ] && grep -q "^status=OK" "$work/keys.meta.txt"; then
		if python3 "$here/check-keybinds.py" "$work/keys.controls.json" "$wb/default_keybinds.json" "Game Boy Controls" "P1 A" > "$work/keys.txt" 2>&1; then
			report "window:keys" PASS "$(cat "$work/keys.txt")"
		else
			report "window:keys" FAIL "$(head -1 "$work/keys.txt")"
		fi
	else
		report "window:keys" FAIL "Chimera did not finish the run: $(tail -2 "$work/keys.log" | tr '\n' ' ' | cut -c1-200)"
	fi
fi

# ---- two Game Boys linked: the link programs, P2's A held, the cable pulled
python3 "$here/make-testprog.py" "$work/progs/master.gb" link=master
python3 "$here/make-testprog.py" "$work/progs/slave.gb" link=slave
mkdir -p "$work/lprobe"
cp "$work/progs/master.gb" "$work/progs/slave.gb" "$work/lprobe/"
printf '{"game":["master.gb"],"game2":["slave.gb"]}' > "$work/lprobe/slots"; printf '{"model":"LINK2","bootRom":"off"}' > "$work/lprobe/settings"
"$runwbx" "$core" "$work/lprobe" --frames 1 --list-panel > "$work/panel-link.out" 2> /dev/null
mkdir -p "$work/lk"
cp "$work/progs/master.gb" "$work/progs/slave.gb" "$work/lk/"
if [ "$frontend" = qt ]; then
	python3 "$here/make-project.py" "$package" "$work/lk/lk.chimeraProject" $((frames + 100)) model=LINK2 bootRom=off \
		"press=P2 A:99:$frames" "press=Toggle Link Connection:199:1" "panel=$work/panel-link.out" \
		-- "game=$work/lk/master.gb" "game2=$work/lk/slave.gb" > "$work/lk.log" 2>&1
else
	python3 "$here/movie-txt.py" "$work/panel-link.out" $((frames + 100)) "$work/lk/lk.movie.txt" \
		"press=P2 A:99:$frames" "press=Toggle Link Connection:199:1" > "$work/lk.log" 2>&1
	"$runner" --new-project "$work/lk/lk.chimeraProject" "$package" "$work/lk/master.gb" "$work/lk/lk.movie.txt" \
		--file "game2=$work/lk/slave.gb" --settings '{"model":"LINK2","bootRom":"off"}' >> "$work/lk.log" 2>&1
fi
"$runner" --project "$work/lk/lk.chimeraProject" "$package" --files "$work/lk" --frames "$frames" \
	--dump "P2 WRAM=$work/lk-engine.ram.bin" > "$work/lk-engine.log" 2>&1
if ! run_frontend lk "$base_cfg" "$frames" "P2 WRAM"; then
	report "window:link" FAIL "Chimera did not finish the run: $(value lk detail) $(tail -2 "$work/lk.log" | tr '\n' ' ' | cut -c1-200)"
elif [ "$(value lk frames)" = "$frames" ] && [ "$(value lk width)x$(value lk height)" = 320x144 ] && [ -s "$work/lk-engine.ram.bin" ] && cmp -s "$work/lk-engine.ram.bin" "$work/lk.ram.bin" \
	&& [ "$(r "$work/lk.ram.bin" padSeen) $(r "$work/lk.ram.bin" linkCount)" = "1 200" ]; then
	report "window:link" PASS "two linked Game Boys ran $frames frames in the window ($frontend), side by side at 320x144, with P2's A held and the cable pulled at frame 200 (P2 saw A, and its transfers stopped at $(r "$work/lk.ram.bin" linkCount)); P2's work memory is what the headless runner leaves"
else
	report "window:link" FAIL "frames $(value lk frames) of $frames, picture $(value lk width)x$(value lk height), or P2's memory differs from the headless runner's ($(r "$work/lk.ram.bin" padSeen) $(r "$work/lk.ram.bin" linkCount))"
fi

# ---- the New Project window's suggestion, through Chimera's own helper
# (chimera-run --suggest asks the core about a project's files). CSX's
# chimera-run refuses --project with --suggest (it takes a single game
# file, which cannot name a second slot's file), so there the leg is
# skipped; the gate's link:suggest leg asks the same question of the
# native runner instead.
python3 "$here/make-testprog.py" "$work/progs/testprog.gbc"
if [ "$frontend" = csx ]; then
	report "window:suggest" SKIP "this chimera-run's --suggest takes a single game file, not a project with a game2 slot; the gate's link:suggest asks run-native instead"
else
	mkdir -p "$work/sg"
	cp "$work/progs/master.gb" "$work/progs/testprog.gbc" "$work/sg/"
	python3 "$here/make-project.py" "$package" "$work/sg/sg.chimeraProject" 1 model=LINK2 bootRom=on \
		-- "game=$work/sg/master.gb" "game2=$work/sg/testprog.gbc" > "$work/sg.log" 2>&1
	"$runner" --project "$work/sg/sg.chimeraProject" "$package" --files "$work/sg" --suggest > "$work/suggest.out" 2> "$work/suggest.err"
	if python3 -c "import json, sys; v = json.load(open(sys.argv[1]))['values']; sys.exit(0 if v == {'linkModel1': 'GB', 'linkModel2': 'GBC'} else 1)" "$work/suggest.out" 2> /dev/null; then
		report "window:suggest" PASS "asked as the New Project window asks, the core suggests a Game Boy for P1's .gb game and a Game Boy Color for P2's .gbc: $(cat "$work/suggest.out" | cut -c1-120)"
	else
		report "window:suggest" FAIL "the answer was: $(cat "$work/suggest.out" "$work/suggest.err" | tr '\n' ' ' | cut -c1-200)"
	fi
fi

# ---- the trace in the window: Lua's trace library, where there is one
# (CSX 1.8.1+). The log must be the harness runner's trace of the same
# frames word for word (the window writes the two columns two spaces
# apart where the trace itself tab-separates them). A frontend whose
# Lua has no trace library answers SKIPTRACE from the script instead.
tframes=60
make_project trt "$tframes" "$work/progs/testprog.gb" bootRom=off
"$nativebin" "$work/probe" --frames "$tframes" --trace-out "$work/trc-harness.txt" > "$work/trc-harness.log" 2>&1
sed 's/\t/  /g' "$work/trc-harness.txt" > "$work/trc-harness.flat.txt"
printf 'frames=%s\nlog=%s\nmeta=%s\n' "$tframes" "$work/trc.log" "$work/trc.meta.txt" > "$work/job.trace.txt"
trc_cfg="$base_cfg"; [ "$frontend" = csx ] && trc_cfg="$(csx_cfg trc)"
launch_window "$trc_cfg" "$work/trt/trt.chimeraProject" "$here/frontend-trace.lua" "$work/job.trace.txt" "$work/trc.log.run"
trc_status="$(sed -n 's/^status=//p' "$work/trc.meta.txt" 2>/dev/null)"
if [ "$trc_status" = SKIPTRACE ]; then
	report "window:trace" SKIP "this frontend's Lua has no trace library (CSX 1.8.1+ has one); the trace is covered by the gate's trace legs"
elif [ "$trc_status" = OK ] && [ "$(sed -n 's/^open=//p' "$work/trc.meta.txt")" = true ] \
	&& [ "$(sed -n 's/^start=//p' "$work/trc.meta.txt")" = true ] \
	&& [ "$(sed -n 's/^logging=//p' "$work/trc.meta.txt")" = true ] \
	&& [ "$(sed -n 's/^file=//p' "$work/trc.meta.txt")" = true ] \
	&& [ "$(sed -n 's/^stop=//p' "$work/trc.meta.txt")" = true ] \
	&& [ "$(sed -n 's/^stopfile=//p' "$work/trc.meta.txt")" = true ] \
	&& cmp -s "$work/trc-harness.flat.txt" "$work/trc.log"; then
	report "window:trace" PASS "Lua opened the Trace Logger ($frontend), started it, logged $tframes frames to a file and stopped: $(wc -l < "$work/trc.log") lines, word for word the harness runner's trace of the same frames (the two columns two spaces apart in the file)"
else
	report "window:trace" FAIL "the trace run did not finish cleanly: $(sed -n 's/^detail=//p' "$work/trc.meta.txt" 2>/dev/null) $(tail -2 "$work/trc.log.run" 2>/dev/null | tr '\n' ' ' | cut -c1-200)"
fi

# ---- a game of yours, with the Game Boy Color's boot ROM from Chimera's firmware
game="$(ls "$root"/tests/games-local/*.gbc 2> /dev/null | head -1)"
bios="$root/tests/roms-local/cgb_boot.bin"
if [ -z "$game" ] || [ ! -f "$bios" ]; then
	report "window:refusal" SKIP "needs a .gbc game in tests/games-local and cgb_boot.bin in tests/roms-local"
	report "window:game" SKIP "needs a .gbc game in tests/games-local and cgb_boot.bin in tests/roms-local"
else
	# the boot ROM lives in a folder of its own, which Chimera is told of only
	# by the configuration of the run that is meant to find it
	fwdir="$(mktemp -d)"
	cp "$bios" "$fwdir/cgb_boot.bin"
	make_project nobios 100 "$game" model=GBC "firmware=cgb_boot.bin=$fwdir/cgb_boot.bin"
	refusal_cfg="$base_cfg"
	if [ "$frontend" = csx ]; then
		# Nothing may answer for the boot ROM: CSX would otherwise find
		# a dump in its own Firmware folder (the build's Firmware/test
		# dumps) and open the project anyway. Point its Firmware path
		# at an empty folder and forget every remembered choice.
		mkdir -p "$work/no-firmware"
		refusal_cfg="$(csx_cfg nobios)"
		python3 -c 'import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["CoreFirmware"] = {}
for e in d.get("PathEntries", {}).get("Paths", []):
    if e.get("Type") == "Firmware":
        e["Path"] = sys.argv[2]
json.dump(d, open(p, "w"), indent=2)' "$refusal_cfg" "$work/no-firmware"
	fi
	if run_frontend nobios "$refusal_cfg" 1 ""; then
		report "window:refusal" FAIL "the project opened without the boot ROM"
	elif grep -q "cgb_boot.bin" "$work/nobios.log"; then
		report "window:refusal" PASS "without the boot ROM the project is not opened, and the file is named: $(grep -o "[^.]*cgb_boot\.bin[^.]*" "$work/nobios.log" | head -1 | cut -c1-120)"
	else
		report "window:refusal" FAIL "refused, but the file is not named: $(tail -2 "$work/nobios.log" | tr '\n' ' ' | cut -c1-200)"
	fi
	if [ "$frontend" = qt ]; then
		python3 "$here/settings-config.py" "$work/settings.fw.json" '{}' "{\"cgb_boot.bin\": \"$fwdir/cgb_boot.bin\"}"
		fw_cfg="$work/settings.fw.json"
	else
		# CSX remembers a hand-chosen firmware file in its settings'
		# CoreFirmware map, keyed "<core name>/<firmware id>".
		fw_cfg="$(csx_cfg fw)"
		python3 -c 'import json, sys
p = sys.argv[1]
d = json.load(open(p))
d.setdefault("CoreFirmware", {})["Gambatte/cgb_boot.bin"] = sys.argv[2]
json.dump(d, open(p, "w"), indent=2)' "$fw_cfg" "$fwdir/cgb_boot.bin"
	fi
	gframes=1500
	make_project gm $((gframes + 100)) "$game" model=GBC "firmware=cgb_boot.bin=$fwdir/cgb_boot.bin" "press=P1 Start:599:5" "press=P1 A:899:5" "press=P1 Start:1099:5"
	"$runner" --project "$work/gm/gm.chimeraProject" "$package" --files "$work/gm" --firmware "cgb_boot.bin=$fwdir/cgb_boot.bin" \
		--frames "$gframes" --dump "WRAM=$work/gm-engine.ram.bin" > "$work/gm-engine.log" 2>&1
	if ! run_frontend gm "$fw_cfg" "$gframes" "WRAM"; then
		report "window:game" FAIL "Chimera did not finish the run: $(value gm detail) $(tail -2 "$work/gm.log" | tr '\n' ' ' | cut -c1-200)"
	elif [ "$(value gm frames)" = "$gframes" ] && [ -s "$work/gm-engine.ram.bin" ] && cmp -s "$work/gm-engine.ram.bin" "$work/gm.ram.bin"; then
		report "window:game" PASS "a project of $(basename "$game") took the boot ROM from Chimera's firmware, ran $gframes frames in the window with Start and A pressed, $(value gm width)x$(value gm height), and left the work memory the headless runner leaves"
	else
		report "window:game" FAIL "frames $(value gm frames) of $gframes, or the work memory differs from the headless runner's"
	fi
	rm -rf "$fwdir"
fi

echo
echo "$ok passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
