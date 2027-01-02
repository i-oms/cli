#!/usr/bin/env bash
# ============================================================================
#  check-gate.sh — no change may bypass the dry-run / read-only gate.
#
#  run_shown, quick, run_tty and w_root (lib/tui.sh) and the writers of
#  lib/sched.sh stop on their own. A tool function that changes something
#  directly (rm, mv, a redirect into a file, systemctl stop, …) has to ask
#  first: `gate "…"` or a look at $GATE. This guard fails when one does not.
#
#  It reads text, not meaning: a function that asks once counts as gated, and
#  only the commands named below are known. Exceptions stand in ALLOW, by reason.
#
#  Run it from anywhere; paths resolve from this script. Exit 0 = clean.
# ============================================================================
set -u

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) || exit 1
cd -- "$ROOT" || exit 1

# tool:function, grouped by why it needs no gate of its own. Scan jobs
# (*_job, scan_*, *_scan) write temp files and caches only and are skipped.
ALLOW='
# the tool'"'"'s own state, caches and settings
backup:bk_fail backup:bk_lock backup:bk_log backup:bk_running backup:bk_unlock db:q_write health:hl_hist_append
backup:bk_hist_add backup:bk_verdict backup:bk_jobs_backup backup:bk_sweep backup:bk_job_open backup:en_list backup:dr_note backup:dr_write backup:dr_end
health:hl_hist_trim health:hl_state_dir health:hl_write_last net:save_conf net:save_state proc:pr_state_dir proc:pr_oom proc:pr_cgroups proc:tool_check
fleet:save_state storage:save_smart security:files_store metrics:shrink metrics:tidy metrics:prom_file metrics:do_sample
# bodies that only run through run_shown / quick / w_root, or after a gate
backup:bk_dest_ready backup:dr_pg backup:dr_my backup:dr_mkdir backup:dr_drop backup:dr_folder backup:dr_redis
backup:dr_unzip backup:dr_kill
backup:bk_manifest backup:bk_clear backup:bk_stop backup:bk_copy backup:co_put backup:co_prune backup:co_unfinished backup:bk_limit_on backup:bk_limit_off
backup:bk_ping_put backup:en_run backup:al_stage backup:el_repo backup:el_list backup:el_run backup:cfg_stage cron:ct_backup cron:ct_install db:db_private db:db_client db:db_sql db:db_tool db:sr_do disk:do_archive
docker:bulk_stop_paused docker:stop_paused env:backup_file firewall:arm_rollback firewall:do_persist hosts:hf_backup
runners:do_new runners:up_unpack runners:up_drop runners:new_one runners:pkg_get runners:pkg_unpack runners:rn_as runners:rn_bg_start
runners:rn_bg_stop runners:rn_svc runners:rn_unit services:win_backup services:win_restart services:win_stop_wait
ssh:tun_down ssl:acme_manual ssl:acme_tee ssl:ini_write vpn:vp_append_peer vpn:vp_backup vpn:vp_del_peer
vpn:vp_set_privkey mail:ex_bg queues:bk_sh queues:bk_http wsl:do_compact wsl:wt_backup wsl:wt_write cron:run_cronlike
db:sr_http docker:log_helper firewall:do_restore runners:rn_token updates:apt_lists
# scripts that only read, and checks the user wrote
health:hl_custom_start vpn:vp_confs vpn:vp_ovpn system:show_raw storage:users_of security:collect_linux security:key_in
# temp files, and helper processes the function started itself
backup:bk_verify_file backup:bk_toc cron:do_restore db:b64 db:db_page_filter db:db_qz db:db_tmp_trap net:ni_rest db:dr_rows db:q
db:q_editor db:q_exec db:e db:g db:mg_tmp db:mg_client db:mg_tool db:mg_q db:mg_q_exec db:ms_client db:ms_q_exec db:pl_client db:pl_ask db:sr_doc_fetch db:sr_doc_one db:sr_doc_page db:sr_edit_send db:sr_new_index db:sr_q_exec
disk:watch_run disk:x_entry docker:job_dir fleet:check_one fleet:tool_check git:do_amend git:do_clean git:do_commit git:do_revert git:do_tag_new
git:gt_edit_msg git:gt_ensure_detail git:gt_net_one git:gt_probe health:hl_collect health:hl_prog_add
agents:upd_cmd runners:hq_get runners:rn_queue runners:hg_list health:main hosts:do_import hosts:do_raw hosts:hf_emit hosts:get hosts:note hosts:run hosts:rf_do hosts:tool_check hosts:main hosts:print_json hosts:print_plain
hosts:cli_verb ports:save_state hosts:replace_with logs:find_run_show logs:lg_event_blocks logs:lg_find_run logs:lg_follow_many logs:lr_test logs:lg_os_blocks logs:lg_tmpdir
net:job_collect net:nk_cap_dns net:nk_cert_fetch net:start_trace net:stop_trace net:stop_trace_quiet
ports:docker_map proc:main proc:pr_dk_names proc:pr_raw_linux proc:print_json proc:print_plain runners:rn_ghjob
cloud:cl_err cloud:cl_na cloud:cl_who cloud:cl_map cloud:cl_bucket cloud:fresh
apps:conf_diff apps:user_argv apps:ap_cat
security:drop_tmp storage:fstab_new metrics:now_rows metrics:show_prom map:ask_dns map:read_tools
runners:rn_meta runners:rn_procs runners:rn_remote runners:rn_sizes runners:rn_tmp
services:do_verify services:sysv_text ssh:derive ssl:pv_test_run ssl:hist_read users:us_win_ps users:us_root_way vpn:vp_ts
wsl:do_kali_first_run wsl:kali_refresh_probe
'

files=(tools/*/run.sh tools/backup/{store,engine,types}.sh tools/db/search.sh tools/db/insight.sh tools/db/advice.sh tools/db/{change,mongo,mssql,pooler}.sh tools/runners/{clean,hub,gitlab,upgrade}.sh tools/wsl/watch.sh tools/*/providers/*.sh)
if [[ ${1:-} == --names ]]; then
	shift
	NAMES=1
else NAMES=0; fi # --names: tool:function only
ALL=1
(($#)) && files=("$@") ALL=0

# LC_ALL=C: the scripts hold UTF-8 that some awks refuse in other locales.
out=$(printf '%s\n' "$ALLOW" | LC_ALL=C awk -v names="$NAMES" -v all="$ALL" '
function flush(  k) {
	k = tool ":" fn
	if (fn != "" && hits != "") {
		if (k in allow) used[k] = 1
		else if (!ok) { if (names) print k; else printf "%s", hits }
	}
	hits = ""; ok = 0; fn = ""
}
NR == FNR { if ($0 !~ /^#/) for (i = 1; i <= NF; i++) allow[$i] = 1; next }
FNR == 1 { flush(); split(FILENAME, p, "/"); tool = p[2] }
/^[A-Za-z_][A-Za-z_0-9]*\(\)/ { flush(); fn = $0; sub(/\(.*/, "", fn) }
/^}/ { flush(); next }
/^[ \t]*#/ { next }
/^[^"]*(dl_keys|KK=\(|PF_TEXT|[ \t][A-Z]+C=\(|[ \t]cmd=\(|SVB_ARGV=\(|ask [a-z]+ |line_toggle )/ { next } # key hints, questions, commands put together for later
fn ~ /_job$|^scan_|_scan$|_scan_/ { next }
/(^|[^A-Za-z])gate "|[$({ ]GATE/ { ok = 1 }
{
	l = $0
	gsub(/(run_shown|run_read|run_tty|cmd_label|w_root|quick) .*/, "", l) # these ask themselves
	gsub(/[0-9]>+ *[^ ;|)]+/, "", l)
	q = l
	gsub(/"[$][{]?(tmp|TMPF|tmpd|tf|raw|T|TD|TMPD|BG_DIR|BG_OUT|TMPDIR|VP_TD)[^A-Za-z_][^ ;]*"?/, "TEMP", q)
	gsub(/"[$][{]?(tmp|TMPF|tmpd|tf|raw|T|TD|TMPD)"/, "TEMP", q)
	v = l # the verb rule: quoted text names commands without running them
	gsub(/\047[^\047]*\047/, "S", v)
	gsub(/"[^"]*"/, "S", v)
	if (q ~ /(^[ \t]*|[;&|({!] *|then |do |else |as_root |sudo )(rm|mv|cp|mkdir|rmdir|chmod|chown|ln|touch|kill|tee|truncate|install|crontab|setx|sed -i[^ ]*) ([^;|&]* )?(["$]|\/)/ ||
	    q ~ />>? *"[$]/ && q !~ /\/dev\/(tcp|null)/ ||
	    q ~ /(^[ \t]*|[;&|({!] *|then |do |else )(as_root|sudo) sh / ||
	    l ~ /(rn_api|sr_req "[^"]*") (POST|PUT|PATCH|DELETE)/ || l ~ /sh"? -c "[$]/ ||
	    v ~ /(^[ \t]*|[;&|({!] *|then |do |else |as_root |sudo )(systemctl|launchctl|tm_ctl|dk|docker|git( -C S)?|npm|pipx|brew|wsc|reg_q|wt|firewall-cmd|ufw|nft|tailscale|wg-quick) ([a-zA-Z-]+ )?(start|stop|restart|reload|enable|disable|daemon-reload|mask|unmask|load|unload|bootout|bootstrap|rm|rmi|kill|prune|pull|push|create|commit|checkout|reset|merge|rebase|clean|install|uninstall|delete|add|up|down)( |$)/)
		hits = hits "  " FILENAME ":" FNR ": " fn ": " substr($0, 1, 110) "\n"
}
END { flush(); for (k in allow) if (!(k in used) && !names && all) print "  ALLOW names " k ", which needs no exception (any more)" }
' - "${files[@]}")

if ((NAMES)); then
	printf '%s\n' "$out"
	exit 0
fi
if [[ -n $out ]]; then
	printf 'check-gate: changes that never ask the dry-run / read-only gate (gate "…", lib/tui.sh):\n%s\n' "$out" >&2
	exit 1
fi
printf 'check-gate: every direct change asks the gate\n'
