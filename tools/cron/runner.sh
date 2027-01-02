# runner.sh: what the cron tool puts in front of a job (key H).
#
# The tool copies this file to its state folder, and the crontab line loads it
# from there before the job's own command:
#
#   _cw='/…/jobs-1000/run.sh' _cj='ID lock tmo=600 log=512 ping'; [ -O "$_cw" ] && . "$_cw"; COMMAND
#
# It runs inside the job's own shell: sh, dash, busybox, bash, ksh or zsh, so
# plain sh only, no function-local traps, no word splitting of variables. It
# must never stop a job for a reason of its own: what cannot be written is left
# out. Without this file (-O: and it must be ours) the command runs as it is.
#
# Next to it, per job:
#   ID.hist  s EPOCH LOCALTIME PID [TIME IN CRON_TZ]   a start
#            e CODE START END PID [t]                  an end (t: stopped by tmo)
#            k EPOCH LOCALTIME PID [TIME IN CRON_TZ]   left out, still running (lock)
#            p CURLCODE                                the ping did not work
#   ID.lock  a link whose text is the PID of the running job and that process's start
#   ID.log   its output (log=KB), ID.log.1 the part before
#   ID.ping  curl options with the address (ping); never on a command line
_cp() (# command... : with the system's programs at hand, whatever PATH the job has
	PATH=$PATH:/usr/bin:/bin
	"$@"
)
_csay() { (umask 077 && echo "$@" >>"$_cf.hist") 2>/dev/null; }
_cid() { # pid : what tells this process from a later one with its number
	if [ -r "/proc/$1/stat" ]; then
		_cp sed 's/.*) //' "/proc/$1/stat" 2>/dev/null | _cp cut -d ' ' -f 20
	else
		_cp env LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | _cp tr -s ' ' _
	fi
}
_calive() { # "pid:start" : 0 while that very process runs
	kill -0 "${1%%:*}" 2>/dev/null && [ "$(_cid "${1%%:*}")" = "${1#*:}" ]
}
_ckids() { # pid : everything it started, and what those started
	{
		_cp cat /proc/[0-9]*/stat 2>/dev/null | _cp awk '{ p = $1; sub(/^.*\) /, ""); print p, $2 }'
		_cp ps -A -o pid= -o ppid= 2>/dev/null
	} | _cp awk -v r="$1" '
		{ p[$1] = $2 }
		END {
			w[r] = 1
			do { m = 0; for (c in p) if (!(c in w) && (p[c] in w)) { w[c] = 1; m = 1; print c } } while (m)
		}'
}
_cend() { # the job ended with $_ce
	trap '' TERM
	_cz=$(_cp date +%s)
	[ -z "$_cv" ] || kill "$_cv" 2>/dev/null
	_csay e "$_ce" "$_cs" "$_cz" "$$" $_cto
	if [ -n "$_cl" ]; then
		echo "--- end: exit $_ce after $((_cz - _cs))s"
		if [ "$(_cp wc -c <"$_cf.log")" -gt "$((_cl * 1024))" ] 2>/dev/null; then
			(umask 077 && _cp tail -c "$((_cl * 1024))" "$_cf.log" >"$_cf.log.1" && : >"$_cf.log") 2>/dev/null
		fi
	fi
	_cp rm -f "$_cf.late.$$"
	case "$_cj " in *' lock '*) [ "$(_cp readlink "$_cf.lock" 2>/dev/null)" != "$_cm" ] || _cp rm -f "$_cf.lock" ;; esac
	case "$_cj " in *' ping '*)
		if [ "$_ce" = 0 ] && [ -r "$_cf.ping" ]; then
			_cp curl -q -K "$_cf.ping" </dev/null >/dev/null 2>&1 || _csay p "$?"
		fi
		;;
	esac
}

if [ "${1:-}" = --watch ]; then # PID ITS-START SECONDS BASE : ends that job when its time is up
	_cf=$5
	(
		PATH=$PATH:/usr/bin:/bin
		trap 'kill -KILL $! 2>/dev/null; exit 0' TERM
		sleep "$4" &
		wait $!
		[ "$(_cid "$2")" = "$3" ] || exit 0
		(umask 077 && : >"$_cf.late.$2")
		_ck=$(_ckids "$2")
		# The job's shell first: it acts on this as soon as its program is gone.
		kill -TERM "$2" 2>/dev/null
		kill -TERM $_ck 2>/dev/null
		for _ci in 1 2 3 4 5 6 7 8 9 10; do
			_cn=0
			for _cq in $_ck; do ! kill -0 "$_cq" 2>/dev/null || _cn=1; done
			[ "$_cn" = 1 ] || break
			sleep 1
		done
		kill -KILL $_ck $(_ckids "$2") 2>/dev/null
		sleep 5
		[ "$(_cid "$2")" != "$3" ] || kill -KILL "$2" 2>/dev/null
	) </dev/null >/dev/null 2>&1 &
	echo $!
	exit 0
fi

if [ -O "${_cw%/*}" ]; then
	_cf=${_cw%/*}/${_cj%% *}
	_cl='' _ct='' _cv='' _cto='' _cx='' _ch='' _cgo=1
	case "$_cj " in *' log='*) _cl=${_cj#* log=} _cl=${_cl%% *} ;; esac
	case "$_cj " in *' tmo='*) _ct=${_cj#* tmo=} _ct=${_ct%% *} ;; esac

	_cs=$(_cp date +%s)
	_cd="$(_cp date +%Y%m%d%H%M) $$"
	[ -z "${CRON_TZ:-}" ] || _cd="$_cd $(_cp env TZ="$CRON_TZ" date +%Y%m%d%H%M)"
	_cm=$$:$(_cid $$)
	case "$_cj " in *' lock '*)
		for _ci in 1 2 3; do # again when it was released between the two looks
			! _cp ln -s "$_cm" "$_cf.lock" 2>/dev/null || break
			_ch=$(_cp readlink "$_cf.lock" 2>/dev/null)
			[ -z "$_ch" ] || break
		done # still none: no lock can be made here, and the job runs without one
		if [ -n "$_ch" ]; then
			_cgo=0
			if _calive "$_ch"; then
				:
			elif _cp ln -s "$_cm" "$_cf.take" 2>/dev/null; then
				# Left by a crash. One at a time may clear it, and only while it is still that one.
				[ "$(_cp readlink "$_cf.lock" 2>/dev/null)" != "$_ch" ] || _cp rm -f "$_cf.lock"
				! _cp ln -s "$_cm" "$_cf.lock" 2>/dev/null || _cgo=1
				_cp rm -f "$_cf.take"
			elif ! _calive "$(_cp readlink "$_cf.take" 2>/dev/null)"; then
				_cp rm -f "$_cf.take"
			fi
		fi
		;;
	esac
	if [ "$_cgo" = 0 ]; then
		_csay k "$_cs" "$_cd"
		exit 0
	fi

	if [ -f "$_cf.hist" ] && [ "$(_cp wc -l <"$_cf.hist")" -gt 600 ] 2>/dev/null; then
		(umask 077 && _cp tail -n 400 "$_cf.hist" >"$_cf.hist.$$" && _cp mv -f "$_cf.hist.$$" "$_cf.hist") 2>/dev/null
	fi
	_csay s "$_cs" "$_cd"
	trap '_ce=${_cx:-$?}; _cend; exit "$_ce"' 0
	if [ -n "$_cl" ]; then
		if (umask 077 && echo "--- start: $(_cp date '+%Y-%m-%d %H:%M:%S')" >>"$_cf.log") 2>/dev/null; then
			exec >>"$_cf.log" 2>&1
		else
			_cl=''
		fi
	fi
	if [ -n "$_ct" ]; then
		trap '_cx=143; [ ! -e "$_cf.late.$$" ] || _cx=124 _cto=t; exit "$_cx"' TERM
		# A program of its own: a "wait" in the job must not wait for it, and it
		# is the same sh whatever shell the job has.
		_cv=$(/bin/sh "$_cw" --watch "$$" "${_cm#*:}" "$_ct" "$_cf" 2>/dev/null)
	fi
fi
