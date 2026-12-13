#!/bin/bash
# Language and keyboard scenarios (Debian 12), as root on a test machine:
#
#   bash 22-language-keyboard-scenarios.sh
#
# YaST is driven through its command line (yast keyboard / yast language) and
# the real system state is checked: /etc/default/keyboard (keyboard-configuration,
# written by systemd-localed), /etc/locale.gen + locale-gen (locales) and
# /etc/default/locale. The original files are saved first and restored at the
# end, locales regenerated. Y2DIR may point to sources to test them unpackaged.
set -uo pipefail
export LANG=C.UTF-8 TERM=xterm
failed=0
SAVE=/root/lang-kbd-state

check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; failed=1; fi
}
kbd() { grep -E "^$1=" /etc/default/keyboard | cut -d= -f2- | tr -d '"'; }
loc() { grep -E "^$1=" /etc/default/locale | cut -d= -f2- | tr -d '"'; }
gen() { grep -Eq "^$1 UTF-8\$" /etc/locale.gen; }

mkdir -p "$SAVE"
cp -a /etc/default/keyboard /etc/default/locale /etc/locale.gen "$SAVE/"
[ -e /etc/vconsole.conf ] && cp -a /etc/vconsole.conf "$SAVE/"

# known starting point (the saved files are put back at the end): English (US)
# keyboard, en_US the only generated language
yast keyboard set layout=english-us >/dev/null 2>&1
grep -qE "^en_US.UTF-8 UTF-8" /etc/locale.gen || echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
sed -i -E '/^en_US.UTF-8 UTF-8/!s/^([^#].* UTF-8)$/# \1/' /etc/locale.gen
locale-gen >/dev/null 2>&1
localectl set-locale LANG=en_US.UTF-8 LANGUAGE=en_US:en

# --- keyboard ---
# open X session (desktop or login screen): its authorization file
XAUTH=$(ps -eo args | grep -oP '^/usr/lib/xorg/Xorg.* -auth \K\S+' | head -1)
xquery() { DISPLAY=:0 XAUTHORITY="$XAUTH" setxkbmap -query 2>/dev/null; }
has_x() { [ -n "$XAUTH" ] && [ -S /tmp/.X11-unix/X0 ] && command -v setxkbmap >/dev/null; }
check "keyboard summary: english-us" bash -c 'yast keyboard summary 2>&1 | grep -q "english-us"'
check "keyboard list: every XKB layout and variant (more than 500)" bash -c '[ "$(yast keyboard list 2>&1 | grep -c "(")" -gt 500 ]'
check "keyboard list: XKB variants (be-oss, fr-bepo)" bash -c 'l=$(yast keyboard list 2>&1); for c in be-oss fr-bepo; do echo "$l" | grep -q "^$c " || exit 1; done'

kbd_for() { ruby -I /usr/share/YaST2/lib -e 'require "yast"; Yast.import "Keyboard"; print Yast::Keyboard.GetKeyboardForLanguage(ARGV[0], "")' "$1" 2>/dev/null; }
check "keyboard for fr_BE: belgian (Debian installer table)" test "$(kbd_for fr_BE)" = belgian
check "keyboard for fr_CH: french-ch" test "$(kbd_for fr_CH)" = french-ch

yast keyboard set layout=french-ch >/dev/null 2>&1
check "french-ch: XKBLAYOUT=ch" test "$(kbd XKBLAYOUT)" = ch
check "french-ch: XKBVARIANT=fr" test "$(kbd XKBVARIANT)" = fr
check "french-ch: model kept (pc105)" test "$(kbd XKBMODEL)" = pc105
check "french-ch: no /etc/vconsole.conf" test ! -e /etc/vconsole.conf
check "french-ch: localectl sees it" bash -c 'localectl status | grep -q "X11 Variant: fr"'
check "french-ch: console reloaded" systemctl is-active keyboard-setup.service
# what running X servers read (udev imports /etc/default/keyboard into the keyboards)
udev_layout() { for d in /dev/input/event*; do udevadm info -q property "$d" | grep -q "^ID_INPUT_KEY=1" && { udevadm info -q property "$d" | sed -n "s/^XKBLAYOUT=//p"; return; }; done; }
check "french-ch: X servers get it from udev (XKBLAYOUT=ch)" test "$(udev_layout)" = ch
check "french-ch: summary" bash -c 'yast keyboard summary 2>&1 | grep -q "french-ch"'

yast keyboard set layout=russian >/dev/null 2>&1
check "russian: XKBLAYOUT=us,ru (Latin layout first, as the Debian installer)" test "$(kbd XKBLAYOUT)" = "us,ru"
check "russian: Alt+Shift switch" bash -c 'grep -q "grp:alt_shift_toggle" /etc/default/keyboard'
check "russian: summary" bash -c 'yast keyboard summary 2>&1 | grep -q "russian"'

# Xorg recreates the keyboards from udev after YaST's setxkbmap, with the
# variant and options of the last keymap: YaST must set the layout again
yast keyboard set layout=belgian >/dev/null 2>&1
check "russian -> belgian: XKBLAYOUT=be" test "$(kbd XKBLAYOUT)" = be
if has_x; then
  sleep 3
  check "russian -> belgian: open X session is be, no russian variant or options left" bash -c \
    "q=\$(DISPLAY=:0 XAUTHORITY='$XAUTH' setxkbmap -query); echo \"\$q\" | grep -qE '^layout: +be\$' && ! echo \"\$q\" | grep -qE '^(variant|options):'"
fi

yast keyboard set layout=be-oss >/dev/null 2>&1
check "be-oss (XKB only): XKBLAYOUT=be" test "$(kbd XKBLAYOUT)" = be
check "be-oss (XKB only): XKBVARIANT=oss" test "$(kbd XKBVARIANT)" = oss
check "be-oss (XKB only): switch option removed" bash -c '! grep -q "grp:" /etc/default/keyboard'
check "be-oss (XKB only): summary" bash -c 'yast keyboard summary 2>&1 | grep -q "be-oss"'

yast keyboard set layout=am >/dev/null 2>&1
check "am (XKB only, Armenian): XKBLAYOUT=us,am" test "$(kbd XKBLAYOUT)" = "us,am"

yast keyboard set layout=english-us >/dev/null 2>&1
check "english-us: XKBLAYOUT=us" test "$(kbd XKBLAYOUT)" = us
check "english-us: switch option removed" bash -c '! grep -q "grp:" /etc/default/keyboard'
# an open X session (desktop) follows, without the variant or options of before
if [ -n "$XAUTH" ] && [ -S /tmp/.X11-unix/X0 ] && command -v xkbcomp >/dev/null; then
  check "english-us: open X session is us, nothing left of before" bash -c \
    "DISPLAY=:0 XAUTHORITY='$XAUTH' xkbcomp -xkb :0 - 2>/dev/null | grep -q 'xkb_symbols \"pc+us+inet(evdev)\"'"
fi

# --- language ---
check "language summary: en_US" bash -c 'yast language summary 2>&1 | grep -q "en_US"'
check "language list: Debian locales (fr_BE, de_AT, nl_BE)" bash -c 'l=$(yast language list 2>&1); for c in fr_BE de_AT nl_BE; do echo "$l" | grep -q "^$c "|| exit 1; done'
check "language list: more than 300 languages" bash -c '[ "$(yast language list 2>&1 | grep -c "^[a-z]")" -gt 300 ]'

yast language set lang=fr_BE >/dev/null 2>&1
check "fr_BE: in /etc/locale.gen" gen fr_BE.UTF-8
check "fr_BE: generated (locale -a)" bash -c 'locale -a | grep -qx fr_BE.utf8'
check "fr_BE: LANG in /etc/default/locale" test "$(loc LANG)" = fr_BE.UTF-8
check "fr_BE: LANGUAGE follows" test "$(loc LANGUAGE)" = "fr_BE:fr"
check "fr_BE: previous primary en_US kept" gen en_US.UTF-8
check "fr_BE: localectl sees it" bash -c 'localectl status | grep -q "LANG=fr_BE.UTF-8"'
check "fr_BE: summary" bash -c 'yast language summary 2>&1 | grep -q "fr_BE"'

yast language set lang=fr_BE languages=fr_BE,de_DE,en_US >/dev/null 2>&1
check "secondary de_DE: generated" bash -c 'locale -a | grep -qx de_DE.utf8'

yast language set lang=en_US languages=en_US,fr_BE >/dev/null 2>&1
check "de_DE removed from the secondary languages: commented out" bash -c 'grep -q "^# de_DE.UTF-8 UTF-8" /etc/locale.gen'
check "de_DE: no longer generated" bash -c '! locale -a | grep -qx de_DE.utf8'
check "back to en_US: LANG" test "$(loc LANG)" = en_US.UTF-8
check "back to en_US: LANGUAGE" test "$(loc LANGUAGE)" = "en_US:en"

yast language set lang=xx_XX >/dev/null 2>&1
check "unknown language refused, nothing changed" test "$(loc LANG)" = en_US.UTF-8

# --- restore ---
cp -a "$SAVE/keyboard" /etc/default/keyboard
cp -a "$SAVE/locale" /etc/default/locale
cp -a "$SAVE/locale.gen" /etc/locale.gen
rm -f /etc/vconsole.conf
[ -e "$SAVE/vconsole.conf" ] && cp -a "$SAVE/vconsole.conf" /etc/
locale-gen >/dev/null 2>&1
systemctl restart systemd-localed keyboard-setup.service
udevadm trigger --subsystem-match=input --action=change
udevadm settle --timeout=5
if has_x; then
  # Xorg may undo setxkbmap while it handles the udev events: set it until it holds
  for try in 1 2 3 4; do
    DISPLAY=:0 XAUTHORITY="$XAUTH" setxkbmap -option '' -model "$(kbd XKBMODEL)" -layout "$(kbd XKBLAYOUT)" \
      -variant "$(kbd XKBVARIANT)" -option "$(kbd XKBOPTIONS)"
    sleep 1
    q=$(xquery)
    echo "$q" | grep -qE "^layout: +$(kbd XKBLAYOUT)\$" &&
      [ "$(echo "$q" | sed -n 's/^variant: *//p')" = "$(kbd XKBVARIANT)" ] &&
      [ "$(echo "$q" | sed -n 's/^options: *//p')" = "$(kbd XKBOPTIONS)" ] && break
  done
fi
check "restored: keyboard file" cmp -s "$SAVE/keyboard" /etc/default/keyboard
check "restored: locale file" cmp -s "$SAVE/locale" /etc/default/locale
check "restored: locale.gen" cmp -s "$SAVE/locale.gen" /etc/locale.gen

exit $failed
