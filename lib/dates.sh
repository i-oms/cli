#!/usr/bin/env bash
# ============================================================================
#  lib/dates.sh — pure-bash calendar arithmetic shared by the ssl and users
#  tools (no `date -d`, which BSD lacks; no fork)
#
#  A data library: sourcing it only defines `dt_*` functions; it never draws,
#  reads input or writes files, and it does not need lib/tui.sh (the ssl
#  tool's scheduler path `--renew-due` and every --list use it).
#
#    dt_civil Y M D     -> CIV, days since 1970-01-01 (proleptic Gregorian;
#                         leading zeros are fine)
#    dt_from_iso DATE   YYYY-MM-DD -> CIV; 1 when it is not such a date
#                         (month 1–12, day 1–31)
#    dt_to_iso DAYS     days since 1970-01-01 -> DT ("2026-12-03")
#
#  Algorithms: Howard Hinnant's days_from_civil / civil_from_days.
#  Bash 3.2-safe.
# ============================================================================

if [[ -n ${_DT_LIB_LOADED:-} ]]; then return 0; fi
_DT_LIB_LOADED=1

dt_civil() { # y m d -> CIV, days since 1970-01-01 (proleptic Gregorian)
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy
	((m <= 2)) && y=$((y - 1))
	if ((y >= 0)); then era=$((y / 400)); else era=$(((y - 399) / 400)); fi
	yoe=$((y - era * 400))
	if ((m > 2)); then doy=$(((153 * (m - 3) + 2) / 5 + d - 1)); else doy=$(((153 * (m + 9) + 2) / 5 + d - 1)); fi
	CIV=$((era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468))
}

dt_from_iso() { # YYYY-MM-DD -> CIV; 1 when not a date
	[[ $1 =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]] || return 1
	local m=$((10#${BASH_REMATCH[2]})) d=$((10#${BASH_REMATCH[3]}))
	((m >= 1 && m <= 12 && d >= 1 && d <= 31)) || return 1
	dt_civil "${BASH_REMATCH[1]}" "$m" "$d"
}

dt_to_iso() { # days-since-epoch -> DT ("2026-12-03")
	local z=$(($1 + 719468)) era doe yoe y doy mp dd mm
	era=$(((z >= 0 ? z : z - 146096) / 146097))
	doe=$((z - era * 146097))
	yoe=$(((doe - doe / 1460 + doe / 36524 - doe / 146096) / 365))
	y=$((yoe + era * 400))
	doy=$((doe - (365 * yoe + yoe / 4 - yoe / 100)))
	mp=$(((5 * doy + 2) / 153))
	dd=$((doy - (153 * mp + 2) / 5 + 1))
	mm=$((mp < 10 ? mp + 3 : mp - 9))
	((mm <= 2)) && y=$((y + 1))
	printf -v DT '%04d-%02d-%02d' "$y" "$mm" "$dd"
}
