## 5zg. The dns tool (`tools/dns/`)

DNS zones and records at the provider, what the world sees of them, and the resolvers of this
machine. A sheet tool (ZONES, RECORDS, CHECKS, LOCAL, HISTORY) on `lib/rows.sh`; the providers
and their keys come from `lib/dnskeys.sh` (acme.sh's `account.conf`, filled in by the ssl tool).

**Who is contacted, and when.** Opening the tool, `--list` and `--help` ask nobody. Enter on a
provider reads its zones there and asks dns.google for their NS and DS; Enter on a zone reads
its records. `T` and `--check` ask dns.google and cloudflare-dns.com (DNS over HTTPS) and, with
`dig`, the zone's own name servers; then each mail server of the zone gets one connection on
port 25 (`mx_ports`: bash's `/dev/tcp`, one address each, five seconds, nothing sent, never to a
private address). `--check` reads the providers' zone lists too, unless
`DNS_ZONES` names the zones.

**Keys.** Only `acct_get` reads them. `api` hands them to curl through stdin (`-K -`): not in an
argument, a file, a log or an error text (`AE` is masked). `curl -q` ignores `~/.curlrc`, which
could switch certificate checks off; redirects are not followed, only https is allowed.
`DNS_TEST_API` replaces the providers' addresses in tests and is honoured for
`http://127.0.0.1:PORT` only. `aws` gets its key through the environment.

**One record = one line**, fields split by `\037`: id, type, name (relative, `@` = the zone),
ttl (1 = automatic, 0 = the provider's default), priority, proxied, value, raw, reason why it is
read only. `rec_split` fills `C_*`. Values are normalized: TXT without quotes and in one piece
(only when all of it is quoted), hosts in small letters without the last dot, IPv6 in its short
form, SRV `weight port target`, CAA `0 issue "ca.example"`. `body_of` turns it back into each
provider's JSON. A value with control characters is shown with `?` and becomes read only.

`raw` is JSON exactly as it was received: the whole entry of a set at GoDaddy and Route 53 (what
the records beside a changed one are sent back as), comment and tags at Cloudflare (what the undo
of a delete brings back). It is never re-made from the normalized value.

**Nothing from outside reaches arithmetic or a subscript unchecked.** `form` in `REC_AWK` is the
one way a record leaves an answer: type, TTL, priority, id, proxied and name must have their
form, or the record is read only and the field is emptied. `cell` makes a text safe for a `Y|`
row (`|` splits it), `rec_at` takes an index only when it is a number in range, `recok` checks
every field of a history line, `zone_split` a zone.

**A full temporary folder** must not look like an empty answer: answers stay in memory (no
here-strings, bash 3.2 writes them to a file), jobs end with a line (`end`, `K`) that the reader
asks for, and `batch.json` is read back before it is sent.

**Reading is all or nothing.** `read_pages` fails when one page fails, when the count is not the
provider's total, when a page came twice, or when an answer is not complete JSON / XML. GoDaddy
and the zone lists without a total are read until a page is empty. A missing page
must never look like "this record does not exist".

**Writing** goes through `change` (old → new, question, typed name) and `apply`:

1. read the whole zone again; the old record must be exactly as it was shown;
2. append `sent` to `history.log`, send one request;
3. read the zone again, whatever the answer was, and compare: `done`, `failed` (`AU` 2: a clear
   no and the zone does not show it; `AU` 0: it never left, curl 5 / 6 / 7) or `not confirmed`
   (exit 3: time ran out, 408, 5xx, an answer that cannot be read, or the zone does not show it).
   It is never sent twice. A line that stays `sent` was cut off and is shown as not confirmed;
   undo refuses it. TTL and proxied are compared too: what the provider made of them is said and
   kept in the history.

The history is appended under `ut_lock`; over 4000 lines the newest 2000 stay. An import uses the
reading after one record as the reading before the next, and looks for doubles and CNAME
conflicts inside the file before the first write.

GoDaddy and Route 53 keep all values of a name and type as one set: `set_send` builds the set
from the fresh reading with one line changed. GoDaddy's set is read a second time through
`GET /v1/domains/ZONE/records/TYPE/NAME`, the address its reference describes, and nothing is
sent when the two readings differ. Route 53 gets DELETE (as read) and CREATE in one
batch, so it refuses when the set changed since. GoDaddy has no such check: a change made by
somebody else between the reading and the PUT would be lost. An edit keeps name and type
(renaming = duplicate, then delete), and at Cloudflare sends PATCH, which keeps comment and tags.

**Typed name:** deleting NS, MX or a record of the zone itself; any change of a record that
leads to this machine, or whose name is in `hosts.conf` or `~/.ssh/config`, also through CNAMEs
inside the zone.

**Checked before sending** (`new_rec`): TTL 60-86400 or auto at Cloudflare, from 600 at Porkbun,
the nearest of Linode's steps, 30-604800 elsewhere (Route 53: any); types that are only shown
below are refused for add, the form, duplicate and import. A TTL the record has already may stay.

| Provider     | Read | Write | Source                                                              |
| ------------ | ---- | ----- | ------------------------------------------------------------------- |
| Cloudflare   | yes  | yes   | developers.cloudflare.com/api, DNS records                          |
| DigitalOcean | yes  | yes   | docs.digitalocean.com, domain-records                               |
| GoDaddy      | yes  | yes¹  | developer.godaddy.com/openapi/domains-v1.json                       |
| Linode       | yes  | yes¹  | techdocs.akamai.com/linode-api                                      |
| Vultr        | yes  | yes   | paths and fields from vultr/govultr (the API pages refuse scripts)  |
| Porkbun      | yes  | yes   | porkbun.com/api/json/v3/spec, porkbun.com/llms/dns                  |
| Route 53     | yes² | yes²  | `aws route53`; aliases and routing policies are read only           |
| Namecheap    | yes  | no    | setHosts replaces every record of a zone; fields from go-acme/lego  |

¹ SRV is only shown; at GoDaddy CAA and the zone's own NS too. ² needs the `aws` CLI.

**Port 25 and zone files.** A mail server that cannot be reached is `na`, never a finding: many
networks block outgoing port 25. The note says when another mail server did answer. `local_job`
checks the files of BIND's primary zones with `named-checkzone -i local`; the files come from
`named-checkconf -px` (`-x` hides the keys). Without `-i local` it looks up names outside the
zone (seen with strace, BIND 9.18), and a plain `--list` asks nobody. A file that this account may
not read is "could not be checked"; after 20 seconds the other zones are not checked.

**Limits.** GoDaddy's reference describes reading records by type and name only; the list uses
`GET /v1/domains/ZONE/records`, which is in wide use but not in that document. No provider was
asked with a real key: everything was tested against a fake API built from the pages above.
`dig` is needed to ask a name server itself. International names must be typed in xn-- form.
Vultr's pages do not
say how a TXT value is quoted in an answer: the tool sends it quoted and reads both forms. The
undo of a Cloudflare delete brings comment and tags back, not the id or other settings. Private
zones and names such as `.local`, `.internal` or `.corp` are never sent to public resolvers.
GoDaddy's rule that NS sets cannot be deleted is left to GoDaddy: its refusal is shown.
Import only adds; name servers of the zone itself are not taken from a file. The local resolvers are read, never changed.
Known small gaps: a CNAME at a Cloudflare zone itself cannot be edited; one empty TXT at GoDaddy
blocks changes to the texts beside it; a DigitalOcean text typed with quotes around it is stored,
but reported as not confirmed.
