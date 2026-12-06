#!/bin/sh
# Finds accessibility problems in a repo's tracked docs and web files, for
# health.sh. Run it from the repo's top folder. It prints one line per
# problem:
#
#   alt FILE:LINE  an image with no alt text, so a screen reader skips it or
#                  reads out the file name (alt="" for decoration is fine)
#   lang FILE      an HTML page whose <html> tag has no lang, so a screen
#                  reader has to guess which language to read it in
#   nocheck        the repo has web pages but nothing in CI, the hooks or the
#                  check scripts runs an accessibility checker on them
#
# It reads files with perl, which macOS and Linux both have.

command -v perl >/dev/null || exit 0

set -- '*.md' '*.markdown' '*.html' '*.htm' '*.vue' '*.jsx' '*.tsx' \
	'*.svelte' '*.astro'
# With no files, xargs would still start perl once, reading nothing.
# shellcheck disable=SC2016 # the $ signs belong to perl, not the shell
[ -n "$(git ls-files -- "$@" | head -n 1)" ] &&
	git ls-files -z -- "$@" | xargs -0 perl -0777 -ne '
		sub line_at { 1 + (substr($_, 0, $_[0]) =~ tr/\n//) }
		# A JSX spread ({...props}) may carry the alt, so give it the benefit
		# of the doubt.
		while (/<img\b([^>]*)>/gis) {
			my ($attrs, $at) = ($1, $-[0]);
			print "alt $ARGV:", line_at($at), "\n"
				unless $attrs =~ /\balt\s*=|\{\s*\.\.\./i;
		}
		if ($ARGV =~ /\.(md|markdown)$/i) {
			while (/!\[\s*\]\(/g) {
				print "alt $ARGV:", line_at($-[0]), "\n";
			}
		}
		if ($ARGV =~ /\.html?$/i && /<html\b([^>]*)>/i && $1 !~ /\blang\s*=/i) {
			print "lang $ARGV\n";
		}
	'

# Web pages with no checker. Markdown alone does not count, since GitHub
# renders it accessibly enough. The names are the common checkers: axe,
# pa11y, Lighthouse, html-proofer and veraPDF (for PDFs a site serves).
if [ -n "$(git ls-files -- '*.html' '*.htm' '*.vue' '*.jsx' '*.tsx' '*.svelte' '*.astro' | head -n 1)" ]
then
	where=$(git ls-files -- .github/workflows .githooks package.json Makefile \
		makefile GNUmakefile justfile Justfile .justfile 'scripts/*')
	# shellcheck disable=SC2086 # one argument per file is the point
	if [ -z "$where" ] || ! grep -l -i -E \
		'axe-core|@axe-core|axe-cli|pa11y|lighthouse|html-?proofer|verapdf' \
		$where >/dev/null 2>&1
	then
		echo nocheck
	fi
fi
