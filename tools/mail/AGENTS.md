## 5zl. The mail tool (`tools/mail/`)

The queue, settings, sending domains and log of Postfix or Exim on this machine. A sheet tool
(QUEUE, SETTINGS, DOMAINS, LOG) on `lib/rows.sh`; it keeps no data and writes no file of its own.
`pick_mta` takes Postfix when `postqueue` and `postconf` are there, else `exim4` / `exim`
(`MAIL_MTA` decides when both are). Neither: "not installed", `--check` unknown (3).

**Everything in a mail comes from strangers.** Sender, recipient, reason and log lines go through
`clean` in awk (control characters `?`, `|` becomes `!`), a queue id only into a command when
`id_ok` knows its form (so never `ALL`, never an option), a name only to DNS when `host_ok`
accepts it. A sender that is not shown exactly has `odd` = 1 and cannot be deleted by name.

**Who is contacted, and when.** The scan, `--list` and plain `--check` ask nobody, no DNS either.
DNS is asked when the DOMAINS sheet is opened, or by `--check` with `spf dkim dmarc mx ptr` named or
`MAIL_DOMAINS` set. SPF, DKIM, DMARC and MX are the answer of `cli.sh dns --check … --json`
(`DNS_ZONES`, `DNS_DKIM`), so the limits and public resolvers of that tool apply; PTR is asked
here through the system resolver. Blacklists: after a question (`x`), `MAIL_BLACKLIST=1`, or
`--check blacklist`; only public IPv4 addresses of this server, through its own resolver.
`127.255.255.*` is a refusal, not a listing, and "no answer" counts as "not listed" only when the
test point 127.0.0.2 of that list answers. Removal pages are shown, never opened.

**Reading the queue** (`q_read`): `postqueue -j`, else `postqueue -p` (before Postfix 3.1), or
`exim -bp`; one line per mail with `\037` between the fields and a last line `END`, without which it
is "cut short". A queue that cannot be read is `qerr`, never "empty". Exim's reasons come from
its main log, its arrival time from the id. The screen has 2000 mails, `--list` all.

**Changing** (`tgt_*` → question → `run_op`). Postfix gives a short id to a later mail again. So a
target is id + sender + arrival; after the question `q_now` reads the queue again and `still`
keeps only what is the same. What arrived later is never included. `postsuper` gets the ids on
stdin, Exim 100 at a time. Neither says by its exit code what it did, so the queue is read
once more and what is unchanged is reported (exit 1). Delete wants the id typed for one mail
and the count for the marked ones or for a sender (`--confirm`); a production machine also wants
its name. Exim deliveries (`-M`, `-qf`) run detached: one that is killed halfway can arrive twice.

**View** (`v`) is the only place with the text of a mail: after the key, marked private, 40 lines of the
body, and the temporary copies are emptied at once. The action log has ids and commands only.

**Open relay** (`relay_judge`): every restriction list is walked until something refuses a stranger's
recipient elsewhere; one refusal is enough. `permit_mynetworks` counts as open when `mynetworks`
is wide (`net_class`: /7 or wider is everybody, /8 to /23 public is wide). Ports with their own
restrictions in `master.cf` are judged too. Tables are not read and are named as such. Exim: the
RCPT ACL of `-bP config`, accept rules with only `hosts` before the first refusal. It is a
judgement ("looks"), and nobody is probed.

**Secrets.** `set_row`: for settings that can hold a login only the kind and path of a table, the
rest `***`; everything goes through `act_mask`. DKIM keys are never read by the tool:
`opendkim-testkey` compares one with DNS when it may read it. That program asks the root servers
itself, so "record not found" is unknown, not a warning.

**Test mail** (`T`): plain addresses only, from / to / server shown first, then followed in the log
by its Message-ID for about 40 seconds. Exit 0 only when it was handed over.

**`--check`**: `service`, `queue` (`MAIL_QUEUE_WARN=100`, `_CRIT=1000`), `deferred`
(`MAIL_DEFERRED_WARN=50`, `_CRIT=500`), `relay`. Postfix that does not run is critical on Linux;
on macOS and for Exim it is `na`, since both can be started per mail.

**Checked live** in containers without internet: Postfix 3.7 (Debian) and 3.11 (Alpine, long ids,
own log file), Exim 4.96 (Debian), against a toy server that takes, defers, refuses or hangs:
every verb in every mode, list, JSON, check, the screen in tmux, as root, with sudo and without
rights, Postfix stopped, OpenDKIM running. DNS, PTR and blacklists against a toy DNS. bash 3.2:
the judgements, list, JSON, check and dry runs on recorded output.
With a stand-in only: `journalctl`, a `postqueue` without `-j`, `opendkim-testkey` that
matches or not. Never asked for real: the blacklists.

**Limits.** Not run: macOS, Exim 4.97 ids, Exim with syslog (then there is no log and no reason),
several Postfix instances (`postmulti`). `rspamd`, Exim's own DKIM and ACLs set by lookups are not read.
