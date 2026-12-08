#!/usr/bin/env bash
# =============================================================================
# PHP001 fixer - Symfony Pack
#
# Declared in pack.yml under `fixers:` and run by hooks/pre-write-check.sh when
# a write's one blocking finding is PHP001 (docs/creating-packs.md, On fixers).
# Reads the write's content on stdin. Declines (exit 1) unless the first line
# is the `<?php` opening tag. Otherwise prints the sentence for the model, then
# the content with declare(strict_types=1) inserted after the tag. The gate
# judges that content and, when it is clean, hands the sentence to the model
# with the refusal: the model writes the fix, the gate never does (CR-419).
# =============================================================================
set -uo pipefail

CONTENT=$(cat)
[[ "${CONTENT%%$'\n'*}" =~ ^\<\?php([[:space:]]|$) ]] || exit 1

echo "PHP001: write the file again with declare(strict_types=1); right after the <?php tag, as its first statement, and any code that shared the tag's line below it."
# PHP refuses a declare that is not the very first statement, so code sharing
# the opening line moves below it (CR-226).
printf '%s\n' "$CONTENT" | awk 'NR==1 {rest = substr($0, 6); sub(/^[[:space:]]+/, "", rest); print "<?php"; print ""; print "declare(strict_types=1);"; if (rest != "") {print ""; print rest}; next} {print}'
