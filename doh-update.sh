#!/bin/bash

if (( $# )); then
    printf 'Usage: bash %s\n' "$0" >&2
    exit 2
fi

OUTPUT=doh-list.txt
BASELINE=/dev/null
[[ -e $OUTPUT ]] && BASELINE=$OUTPUT

CONTENT=$(LC_ALL=C awk '
    BEGIN {
        label = "[a-z0-9]([a-z0-9-]*[a-z0-9])?"
        host = label "(\\." label ")*\\.?"
        path = "a-z0-9._~:/@!$&" sprintf("%c", 39) "()*+,;=%-"
        url = "^https://" host "(:[0-9]+)?(/[" path "]*)?" \
            "(\\?[?" path "]*)?(#[?" path "]*)?$"
    }

    function fail(message) {
        failed = 1
        print "Error: " message > "/dev/stderr"
        exit 1
    }

    function end_table() {
        if (partial != "") fail("Incomplete table row at " FILENAME ":" row_number ".")
        column = candidate = may_wrap_comment = 0
    }

    function separator(cells, n,    i) {
        for (i = 1; i <= n; i++)
            if (cells[i] !~ /^[[:space:]]*:?-+:?[[:space:]]*$/) return 0
        return 1
    }

    function valid(endpoint,    authority) {
        if (tolower(endpoint) !~ url) return 0
        authority = substr(endpoint, 9)
        sub(/[/?#].*$/, "", authority)
        if (sub(/^[^:]*:/, "", authority) && (authority + 0 < 1 || authority + 0 > 65535)) return 0
        gsub(/%[[:xdigit:]][[:xdigit:]]/, "", endpoint)
        return index(endpoint, "%") == 0
    }

    function extract(cell,    words, n, i, endpoint, found, location) {
        if (cell !~ /[^[:space:]]/) return
        location = FILENAME ":" row_number "."
        # The wiki uses bare endpoints separated by whitespace or HTML line breaks.
        gsub(/<[Bb][Rr][[:blank:]]*\/?>/, " ", cell)
        n = split(cell, words, /[[:space:]]+/)
        for (i = 1; i <= n; i++) {
            endpoint = words[i]
            if (tolower(endpoint) !~ /https:\/\//) continue
            if (!valid(endpoint)) fail("Invalid or unsupported HTTPS URL at " location)
            found = 1
            if (!seen[endpoint]++) endpoints[++count] = endpoint
        }
        if (!found) fail("No HTTPS URL in endpoint cell at " location)
    }

    FILENAME == ARGV[1] {
        if (tolower($0) ~ /^https:\/\// && !previous[$0]++) total++
        next
    }

    {
        line = $0
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (comment || (!fence && line ~ /^<!--/)) {
            comment = line !~ /-->/
            end_table()
            next
        }
        if (match(line, /^(```+|~~~+)/)) {
            marker = substr(line, 1, RLENGTH)
            if (!fence) fence = marker
            else if (index(marker, fence) == 1 && length(line) == RLENGTH) fence = ""
            end_table()
            next
        }
        if (fence) next
        if (match(line, /^#+[[:blank:]]+/)) {
            heading = tolower(substr(line, RLENGTH + 1))
            sub(/[[:blank:]]+#+$/, "", heading)
            match(line, /^#+/)
            if (heading == "publicly available servers") public_level = RLENGTH
            else if (RLENGTH <= public_level) public_level = 0
            end_table()
            next
        }
        if (!public_level || !line) {
            end_table()
            next
        }

        if (partial != "") {
            if (line ~ /^[|]/) fail("Incomplete table row at " FILENAME ":" row_number ".")
            line = partial " " line
        } else {
            row_number = FNR
        }
        gsub(/\\[|]/, "%7C", line)
        text = line
        gsub(/^[|]|[|]$/, "", text)
        n = split(text, cells, /[|]/)

        if (column) {
            # A row missing its closing pipe may wrap in the endpoint or comment cell.
            if (may_wrap_comment && n == 1 && line !~ /^[|]/ && line ~ /[|]$/) {
                may_wrap_comment = 0
                next
            }
            if (n < 2 && line !~ /^[|]/) fail("Unexpected line in DoH table at " FILENAME ":" row_number ".")
            if (n < width && line !~ /[|]$/) {
                partial = line
                may_wrap_comment = 0
                next
            }
            if (n < column || (partial != "" && n != width))
                fail("Incomplete table row at " FILENAME ":" row_number ".")
            partial = ""
            may_wrap_comment = line ~ /^[|]/ && line !~ /[|]$/
            extract(cells[column])
            next
        }

        if (candidate && n == width && separator(cells, n)) {
            if (found_table || candidates != 1) fail("Expected one public DoH endpoint column.")
            column = candidate
            found_table = 1
            next
        }
        candidate = candidates = 0
        if (n < 2) next
        width = n
        for (i = 1; i <= n; i++) {
            heading = tolower(cells[i])
            gsub(/[^a-z0-9]+/, " ", heading)
            if (heading ~ /^ *((doh|dns over https) (url|endpoint)|base url)( ?s)? *$/) {
                candidate = i
                candidates++
            }
        }
    }

    END {
        if (failed) exit 1
        end_table()
        if (!count) fail("Expected one DoH table with HTTPS endpoints in the public-server section.")
        for (endpoint in previous) if (!(endpoint in seen)) changes++
        for (endpoint in seen) if (!(endpoint in previous)) changes++
        if (total && 100 * changes > 25 * total)
            fail("DoH list change exceeds 25% (" changes " changes across " total " existing URLs).")
        if (changes) for (i = 1; i <= count; i++) print endpoints[i]
    }
' "$BASELINE" curl.wiki/DNS-over-HTTPS.md) || exit 1
[[ -n $CONTENT ]] || exit 0

CURRENT_DATE=$(date +"%Y-%m-%d %H:%M:%S") || exit 1
TEMP_DIR=$(mktemp -d .doh-update.XXXXXX) || exit 1
trap 'rm -rf -- "$TEMP_DIR"' EXIT

cat > "$TEMP_DIR/$OUTPUT" <<EOF && mv -f -- "$TEMP_DIR/$OUTPUT" "$OUTPUT"
! Title: DoH DNS Block Filter
! Description: Filter to block the public available DoH servers.
! Homepage: https://github.com/MohamedElashri/doh-list
! License: https://github.com/MohamedElashri/doh-list/blob/master/LICENSE
! Last modified: $CURRENT_DATE
#
# Full URLs of DoH services:
#
$CONTENT
EOF
