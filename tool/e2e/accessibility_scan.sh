#!/usr/bin/env bash
# The accessibility scan of the installed build on a running emulator, in
# place of the Accessibility Scanner (decision log: Accessibility): you open
# each screen and press Enter; the script dumps it with uiautomator, takes a
# screenshot and checks the app's targets as the Scanner does (`ui.py scan`).
# It goes through the screens at 100 % font, then again at the largest font
# Android offers, 200 % (130 % before Android 14), and puts the emulator's
# font scale back as it was when it ends, also after a failure or Ctrl-C. The
# Kanban screens must show the board of tool/seed_demo_data.py. Prints PASS,
# FAIL or SKIP per check and exits 1 when one failed, 2 when the scan could
# not run; the output folder gets the log, the dumps, the findings and the
# screenshots.
#
# Usage: tool/e2e/accessibility_scan.sh [--font default|largest] [--screen NAME]... <emulator serial> <output folder>
#        tool/e2e/accessibility_scan.sh --list
#
# --font    only that pass (default: both)
# --screen  only that screen (repeatable; default: all, which --list shows)
#
# Only on the AVDs Vikunja_Screens and Vikunja_Tablet, with the release build
# installed and signed in; you sign in, and nothing here types a password.
# Changes nothing on the emulator but the font scale. Must run on macOS's
# bash 3.2.
set -euo pipefail
# shellcheck source=tool/e2e/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

all_screens="overview upcoming projects project-list project-table project-gantt kanban kanban-done \
task-sheet task-edit description-editor new-task search account-switcher inbox account account-end \
account-settings labels teams trash widget-settings privacy connection app-language about support-details \
home-widgets"
font_scale_changed=0
old_font_scale=""

usage() {
  sed -n '/^# Usage:/,/--list$/s/^# //p' "${BASH_SOURCE[0]}" >&2
  exit 2
}

screen_hint() {
  case "$1" in
    overview) echo "the Overview tab" ;;
    upcoming) echo "the Upcoming tab" ;;
    projects) echo "the Projects tab" ;;
    project-list) echo "the project Work (Arbeit) in its List view" ;;
    project-table) echo "the project Work (Arbeit) in its Table view" ;;
    project-gantt) echo "the project Work (Arbeit) in its Gantt view" ;;
    kanban) echo "the project Work (Arbeit) in its Kanban view, at its first column" ;;
    kanban-done) echo "the same Kanban board scrolled to its last column, the done column" ;;
    task-sheet) echo "the task Fix the dishwasher (Spülmaschine reparieren), its sheet pulled up" ;;
    task-edit) echo "the edit page of that task" ;;
    description-editor) echo "the description of that task in the editor" ;;
    new-task) echo "the New task sheet with a title typed in that names a date and a label, so that its recognized parts show" ;;
    search) echo "the search with a word typed in that finds tasks" ;;
    account-switcher) echo "the account switcher" ;;
    inbox) echo "the inbox" ;;
    account) echo "the Account tab at its top" ;;
    account-end) echo "the Account tab scrolled to its end" ;;
    account-settings) echo "Account settings" ;;
    labels) echo "Labels" ;;
    teams) echo "Teams" ;;
    trash) echo "Trash" ;;
    widget-settings) echo "Widgets, the page of the home-screen widgets" ;;
    privacy) echo "App lock and privacy" ;;
    connection) echo "the connection settings" ;;
    app-language) echo "App language" ;;
    about) echo "About the app" ;;
    support-details) echo "Support details" ;;
    home-widgets) echo "the home screen with the app's Tasks and Quick add widgets on it" ;;
  esac
}

is_screen() {
  local screen
  for screen in $all_screens; do
    [[ "$screen" != "$1" ]] || return 0
  done
  return 1
}

list_screens() {
  local screen
  for screen in $all_screens; do
    printf '  %s: %s\n' "$screen" "$(screen_hint "$screen")"
  done
}

fonts="default largest"
selected=""
while (($# > 0)); do
  case "$1" in
    --list)
      list_screens
      exit 0
      ;;
    --font)
      (($# >= 2)) || usage
      case "$2" in
        default | largest) fonts="$2" ;;
        *) usage ;;
      esac
      shift 2
      ;;
    --screen)
      (($# >= 2)) || usage
      is_screen "$2" || die "there is no screen $2 (--list shows them)"
      selected="${selected} $2"
      shift 2
      ;;
    -*) usage ;;
    *) break ;;
  esac
done
(($# == 2)) || usage
serial="$1" out="$2"
selected="${selected:-$all_screens}"

release_build() {
  local info
  info="$(shell_ dumpsys package "$package")" || return 1
  ! grep -E '^ *(pkgFlags|flags)=\[.* DEBUGGABLE( |\])' <<<"$info" >/dev/null
}

read_density() {
  local sizes
  sizes="$(shell_ wm density)" || die "cannot read the density of ${serial}"
  density="$(sed -n 's/^Override density: //p' <<<"$sizes")"
  [[ -n "$density" ]] || density="$(sed -n 's/^Physical density: //p' <<<"$sizes")"
  [[ "$density" =~ ^[0-9]+$ ]] || die "${serial} reports the density '${density}'"
}

font_scale_now() {
  shell_ settings get system font_scale
}

# The largest a user can choose in Android's settings; the app sets no limit
# of its own (decision log: Accessibility).
largest_font_scale() {
  if ((api_level >= 34)); then echo 2.0; else echo 1.3; fi
}

set_font_scale() {
  guard_device
  font_scale_changed=1
  adb_ shell settings put system font_scale "$1" >/dev/null || die "cannot set the font scale of ${serial}"
  [[ "$(font_scale_now)" == "$1" ]] || die "${serial} did not take the font scale $1"
}

# Runs from the EXIT trap too, after guard_device stopped the scan, so it
# checks the emulator itself instead of stopping again.
restore_font_scale() {
  ((font_scale_changed)) || return 0
  font_scale_changed=0
  local command=(settings put system font_scale "$old_font_scale") was="$old_font_scale"
  if [[ -z "$old_font_scale" || "$old_font_scale" == null ]]; then
    command=(settings delete system font_scale)
    was="the default"
  fi
  if [[ "$(transport_of "$serial")" == "$adb_transport" && "$(avd_of "$serial")" == "$avd" ]] &&
    adb_ shell "${command[@]}" >/dev/null 2>&1; then
    echo "${avd}: the font scale is back at ${was}"
    return 0
  fi
  if [[ "$(avd_of "$serial")" == "$avd" ]]; then
    echo "warning: the font scale of ${avd} is still changed; put it back with  adb -s ${serial} shell ${command[*]}" >&2
  else
    echo "warning: the font scale of ${avd} is still changed, and ${serial} no longer runs it; once ${avd} runs again, put it back with  adb -s <serial of ${avd}> shell ${command[*]}" >&2
  fi
}

# ask_for <name> <screen>: returns 1 to skip the screen, 2 to stop the scan.
ask_for() {
  local reply
  read -r -p ">>> ${1} on ${avd}: open $(screen_hint "$2"), then press Enter (s skips, q stops) " reply </dev/tty ||
    die "no answer from the terminal"
  guard_device
  case "$reply" in
    s | S) return 1 ;;
    q | Q) return 2 ;;
  esac
}

# shows_column <name> <index>: a title of that column of the demo board.
shows_column() {
  local title args=()
  while IFS= read -r title; do
    args+=("=${title}")
  done < <(ui demo-column "$2")
  ((${#args[@]} > 0)) && shows "$1" "${args[@]}"
}

scan_screen() {
  local name="$1" screen="$2" status=0
  if ! wait_until 20 "$name" ui has-app-text "${out}/${name}.xml"; then
    fail "${name}: the dump holds nodes of the app (see ${name}.png)"
    return 0
  fi
  ui scan "${out}/${name}.xml" "$density" >"${out}/${name}.txt" || status=$?
  case "$status" in
    0) pass "${name}: every target has a name, 48 × 48 dp and a place of its own" ;;
    1)
      fail "${name}: $(wc -l <"${out}/${name}.txt" | tr -d ' ') findings (see ${name}.txt and ${name}.png)"
      sed 's/^/      /' "${out}/${name}.txt"
      ;;
    *) die "ui.py cannot scan ${out}/${name}.xml" ;;
  esac
  # The board must be downloaded, or the scan sees only its empty state.
  case "$screen" in
    kanban) check "${name}: the first column of the demo board" shows_column "$name" 0 ;;
    kanban-done) check "${name}: the done column" shows "$name" boardDoneColumnHint ;;
  esac
}

trap 'restore_font_scale; stop_recording' EXIT
trap 'exit 130' INT TERM
open_output

section "Preflight"
check_emulator
version="$(installed_version_code)"
[[ -n "$version" ]] || die "${package} is not installed on ${serial}: install the release build and sign in first"
check "the installed build (version code ${version}) is a release build" release_build
read_density
ui keys boardDoneColumnHint || die "the app's texts changed: update tool/e2e/accessibility_scan.sh"
old_font_scale="$(font_scale_now)" || die "cannot read the font scale of ${serial}"
note "density ${density} dpi, font scale ${old_font_scale}"

stopped=0
for font in $fonts; do
  case "$font" in
    default) scale=1.0 ;;
    *) scale="$(largest_font_scale)" ;;
  esac
  percent="$(awk -v scale="$scale" 'BEGIN { printf "%d", scale * 100 + 0.5 }')"
  section "Font ${percent} %"
  set_font_scale "$scale"
  for screen in $all_screens; do
    case " ${selected} " in
      *" ${screen} "*) ;;
      *) continue ;;
    esac
    name="${percent}-${screen}"
    answer=0
    ask_for "$name" "$screen" || answer=$?
    case "$answer" in
      1)
        skip "$name"
        continue
        ;;
      2)
        stopped=1
        break
        ;;
    esac
    scan_screen "$name" "$screen"
  done
  ((stopped == 0)) || break
done

restore_font_scale
summary
