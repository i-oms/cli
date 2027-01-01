# frames.sh — the secrets tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the lines a scan prints go
# through the real scan_take and merge; no file, history or folder of this machine is read.
# A fixture never holds a value, not even a made-up one.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SECRETS"
	TUI_DWG="SCT-033"
	# The ages must not change with the day of the test.
	ut_now() { UT_AT=1798761600; }
	# Windows shows no modes; the frames are the same everywhere.
	on_windows() { return 1; }
	return 0
}

fr_rows() {
	local f=${SCRATCH:-${TMPDIR:-/tmp}}/secrets.$$.rows t m o s g w p
	RT_P=(/srv/projects /home/dev) RT_D=(6 3)
	cat >"$f" <<'F'
Y|0|group|/srv/projects|||h||
Y|0|file|shop/.env|0|in git|r||git tracks it: everybody with the repository has it, also from old commits. Change the secrets, then: git rm --cached
Y|0|file|shop/.env.example|1|example|d||
Y|0|file|shop/deploy/a-rather-long-folder-name/service-account-production.json|2|everyone reads|y||every user of this machine can read it, if the folders above let them · x sets 600
Y|0|file|日本語/.env.production|3|not ignored|y||one git add . puts it into the repository: add it to .gitignore
Y|0|file|shop/backup.env.age|4|encrypted|g||
Y|0|file|shop/id_ed25519|5|ok|g||
Y|0|group|FOLDERS|||h||
Y|0|root|/srv/projects|0|depth 6|d||searched this many folders deep · d takes it off the list
Y|0|root|~|1|gone|y||there is no such folder · d takes it off the list
Y|1|group|shop/.env|||h||
Y|1|key|DB_PASSWORD|0,3,DB_PASSWORD|secret|g|24|
Y|1|key|DATABASE_URL_FOR_THE_REPORTING_REPLICA|0,4,DATABASE_URL_FOR_THE_REPORTING_REPLICA|address with password|y|61|same value as DATABASE_URL in 日本語/.env.production and 2 more · not in .env.example
Y|1|key|DEBUG|0,5,DEBUG|on / off|d|< 8|
Y|1|key|ODD|0,6,ODD|text|y|12|an unusual line: this tool only shows it
Y|1|miss|STRIPE_KEY|0,0,STRIPE_KEY|missing|y||.env.example has it, this file does not · i adds it
Y|2|group|/srv/projects/shop|||h||
Y|2|leak|src/config/a-long-name-of-a-source-file.ts:1204|/srv/projects/shop/src/config/a-long-name-of-a-source-file.ts|AWS access key|r|git|in a file git tracks: change the secret first, then take it out
Y|2|leak|test/pay.js:7|/srv/projects/shop/test/pay.js|Stripe test key|y|git|in a file git tracks: change the secret first, then take it out
Y|2|group|SHELL HISTORY|||h||
Y|2|leak|~/.bash_history:991|/home/dev/.bash_history|password in a command|y|history|typed into a shell: change the secret, then delete this line of the file
Y|3|key|shop/.env DB_PASSWORD|0,3,DB_PASSWORD|351 days|y|2026-01-15|its comment
Y|3|afile|shop/id_ed25519|5|12 days|g|2026-12-20|the file's time
Y|4|group|PROGRAMS|||h||
Y|4|prog|age|age|installed|g||z encrypts a file with it
Y|4|prog|vault|vault|sealed|r||https://vault.example.com:8200: nobody can read from it until it is unsealed
Y|4|group|WHAT DECRYPTS|||h||
Y|4|ident|~/.config/sops/age/keys.txt||found|g||the age identity: whoever has it can decrypt
Y|4|group|ENCRYPTED FILES|||h||
Y|4|file|/srv/projects/shop/backup.env.age|4|age|g||encrypted with age · z decrypts it beside itself
Y|4|group|COPIES OF THIS TOOL|||h||
Y|4|copies|env files before a change||3 copies|y||they hold old secrets in plain text, for U · c deletes them
F|end|1
F
	while IFS='|' read -r t m o s g w p; do
		printf 'P\037%s\037%s\037%s\037%s\037%s\0371 1\0371\037%s\0370\037%s\n' "$t" "$m" "$o" "$s" "$g" "$w" "$p"
	done >>"$f" <<'F'
env|644|dev|1797724800|tracked|env file|/srv/projects/shop/.env
example|644|dev|1797724800|tracked|example|/srv/projects/shop/.env.example
cloud|644|a-long-user-name|1767225600|ignored|cloud credentials|/srv/projects/shop/deploy/a-rather-long-folder-name/service-account-production.json
env|600|dev|1797724800|not ignored|env file|/srv/projects/日本語/.env.production
age|600|dev|1797724800|ignored|encrypted with age|/srv/projects/shop/backup.env.age
pem|600|dev|1797724800|no repo|private key|/srv/projects/shop/id_ed25519
F
	P_DEEP=""
	scan_take "$f"
	merge
}

frames_states() {
	printf '%s\n' files intree example longname root keys longkey missing leaks age stores search noresults help settings nofolder nothing busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' odd history vault copies deep toast
}

frames_deep() { printf '%s\n' files keys stores help; }

frames_apply() { # STATE
	local st=$1 t m o s g w p
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_rows
	case $st in
	intree) SEL=1 ;;
	example) SEL=2 ;;
	longname) SEL=3 ;;
	root) SEL=8 ;;
	keys) SHEET=1 SEL=1 ;;
	longkey) SHEET=1 SEL=2 ;;
	odd) SHEET=1 SEL=4 ;;
	missing) SHEET=1 SEL=5 ;;
	leaks) SHEET=2 SEL=1 ;;
	history) SHEET=2 SEL=4 ;;
	deep)
		SHEET=2 SEL=6
		P_DEEP="Y|2|group|COMMITS OF /srv/projects/shop (gitleaks)|||h||
Y|2|leak|old/notes.txt:3|/srv/projects/shop/old/notes.txt|github-pat|r|commit 1b5546a2ad|in commit 1b5546a2ad: taking it out of the file does not take it out of git
"
		merge
		;;
	age) SHEET=3 ;;
	stores) SHEET=4 SEL=1 ;;
	vault) SHEET=4 SEL=2 ;;
	copies) SHEET=4 SEL=8 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	search) SHEET=1 SEARCHING=1 QUERY="data" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	nofolder | nothing)
		P_SCAN=""
		[[ $st == nofolder ]] && RT_P=()
		[[ $st == nothing ]] && SHEET=2
		merge
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="reading your folders…" ;;
	toast) TOAST="not everything was read: /srv/projects: some folders could not be read" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
