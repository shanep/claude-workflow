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
# <<>> opens each name as a plain file. perl -n would use the magic <>, where
# a tracked file named "|cmd;.md" runs cmd and one named ">x.md" empties x.md.
# The -- after the program keeps a name like "-ecode.md" from being read as
# more perl code.
# shellcheck disable=SC2016 # the $ signs belong to perl, not the shell
[ -n "$(git ls-files -- "$@" | head -n 1)" ] &&
	git ls-files -z -- "$@" | xargs -0 perl -e '
		sub line_at { 1 + (substr($_, 0, $_[0]) =~ tr/\n//) }
		# Same length and newlines, so line numbers stay right.
		sub blank { (my $text = shift) =~ tr/\n/ /c; $text }
		local $/;
		while (defined($_ = <<>>)) {
			# Code in Markdown that shows <img> or ![](...) is not an image.
			if ($ARGV =~ /\.(md|markdown)$/i) {
				s{^[ \t]*(`{3,}|~{3,})[^\n]*\n.*?^[ \t]*\1[ \t\r]*$}{blank($&)}gems;
				s{(`+)(?!`).+?(?<!`)\1(?!`)}{blank($&)}ge;
				while (/!\[\s*\]\(/g) {
					print "alt $ARGV:", line_at($-[0]), "\n";
				}
			}
			# A commented-out image is not on the page.
			s{<!--.*?-->}{blank($&)}gse;
			# Quoted strings and {...} expressions are skipped whole, so a >
			# inside one (an arrow function, say) does not end the tag. The
			# Svelte and Astro shorthand {alt}, Angular [alt] and [attr.alt],
			# and a bare alt (the same as alt="") are all an alt. A JSX spread
			# ({...props}) or Vue v-bind="attrs" may carry the alt, so they get
			# the benefit of the doubt.
			while (/<img(?=[\s\/>])((?:"[^"]*"|\x27[^\x27]*\x27|(\{(?:[^{}]|(?2))*\})|[^>"\x27{])*)>/gs) {
				my ($attrs, $at) = ($1, $-[0]);
				print "alt $ARGV:", line_at($at), "\n"
					unless $attrs =~ /(?:^|[\s:\[.])alt(?=\s*=|\]|[\s\/]|$)|(?<![=\w])\{\s*alt\s*\}|\{\s*\.\.\.|(?:^|\s)v-bind\s*=/i;
			}
			if ($ARGV =~ /\.html?$/i && /<html(?=[\s>])([^>]*)>/i && $1 !~ /(?:^|[\s:])lang\s*=/i) {
				print "lang $ARGV\n";
			}
		}
	' --

# Web pages with no checker. Markdown alone does not count, since GitHub
# renders it accessibly enough. The names are the common checkers: axe (and
# its jest, vitest and cypress wrappers), pa11y, Lighthouse (and its lhci),
# html-proofer and veraPDF (for PDFs a site serves).
if [ -n "$(git ls-files -- '*.html' '*.htm' '*.vue' '*.jsx' '*.tsx' '*.svelte' '*.astro' | head -n 1)" ] &&
	! git grep -q -i -E \
		'axe-core|axe-cli|jest-axe|vitest-axe|cypress-axe|pa11y|lighthouse|lhci|html-?proofer|verapdf' \
		-- .github/workflows .githooks .husky package.json '*/package.json' \
		Makefile makefile GNUmakefile justfile Justfile .justfile 'scripts/*'
then
	echo nocheck
fi
