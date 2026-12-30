# Basic syntax coloring validation

## YAML list items and block text, 2026-12-30

At `7db79ae` a multiline value such as `- run: |-` takes its indentation
from the key following the dash. The next key at the same indentation,
such as `env`, resumes normal coloring and can be folded independently.
A bare `- |` takes its indentation from the dash. Tests also cover a
tagged folded scalar and mapping-like punctuation inside literal text.
The installed app and Finder Space both exposed the seven expected
headers in a sample containing all three forms. Script text generated
no false fold controls.

## Configuration, SQL and markup, 2026-12-30

The editor and preview share independent, bounded source scanners for YAML,
TOML, SQL, Markdown, HTML, XML and CSS. They only produce color ranges. They
do not render web pages, resolve external resources or evaluate scripts.
Markdown code fences and HTML script/style bodies are opaque. Dialect-specific
SQL quoting, extended Markdown, YAML schemas and mixed-language parsing are
outside the scope of this basic coloring.

- 48 focused tests passed. These include exact color ranges, incomplete tags
  and quotes, a 180,000-character fence, cancellation, and 60 deterministic
  mixed Unicode and newline samples per language. Spans must be ordered,
  non-overlapping, inside the source and outside surrogate pairs at both ends.
- On macOS 26.5.1, an English Release run with network access denied opened
  all seven `syntax.*` files from `scripts/create-validation-fixtures.py`
  together. Each tab picked the expected language. YAML anchors, block text,
  CSS properties, Markdown links and code fences were visually checked.
  The line-comment shortcut applied `#` in YAML and `--` in SQL. Each Undo
  cleared the corresponding dirty indicator. All seven files compared
  byte-for-byte equal to the original fixtures after quitting.
- Above 200 KiB UTF-8, 20,000 lines or 16,000 colored spans, coloring yields to
  plain text. Checks in the main app do not establish Finder provider selection.

## Earlier C-family, Swift, Go and Rust checks

2026-11-04, Apple M4 / macOS 26.5.1. The language expansion is committed as
`1384198`; conservative raw-string bracket refusal follows in `2e419f6`.

## Implemented behavior

Filename detection and the per-tab Language menu now include Swift, C, C++, Go
and Rust. Lowercase `.c` and `.h` select C; uppercase `.C` and common C++ source
and header extensions select C++. An ambiguous header can use the manual menu.
Each new language uses `//` for the existing line-comment command.

The independently implemented scanner colors common keywords, numbers, strings
and comments. It handles Swift/Rust nested block comments, Swift hash-delimited
and multiline strings, Go raw backticks, Rust character literals versus lifetime
names, Rust raw strings, and C++ prefixed raw strings and numeric separators.
The quote scanner also retains coverage for all previously listed languages.
No grammar, runtime, asset or package was downloaded into the app.

These are basic presentation colors, not a compiler lexer or semantic parser.
Interpolation expressions, regex literals, macro/preprocessor interpretation and
context-sensitive syntax are not fully parsed. The budget stays at 200 KiB UTF-8
and 20,000 lines, with plain-text fallback. Coloring does not drive source edits
or structured ranges. Conservative bracket hints use a separate bounded matcher;
hash-delimited raw syntax now suppresses a hint instead of guessing inside it.

## Automated evidence

- Nine expanded-language tests exercise new and existing languages, exact token
  color spans, Unicode and CRLF, unterminated constructs, a 120,000-character
  malformed hash prefix, active IME text, selection and existing undo/redo.
- Review found and fixed C/C++ string continuation across escaped CRLF and C++
  numeric separators in decimal/hexadecimal exponents. Regressions require the
  following code to retain its correct colors.
- The `1384198` suite passes **259 tests** normally and with network access denied:
  `build/syntax-complete-tests.log`, `build/syntax-complete-offline.log`.
- The following bracket correction passes **15 focused matcher tests**, including
  raw-string bodies and later code, ordinary Python/Shell comments, cancellation
  and limits: `build/bracket-raw-string-tests.log`.

## Native evidence

The English Release app was launched with `sandbox-exec` denying `network*`, using
an isolated recovery directory. Five original synthetic files were opened in
separate tabs. Screenshots showed the expected keyword, number, string and
comment colors for Swift, C, C++, Go and Rust. Swift and Rust nested comments
remained opaque; C++ and Go multiline raw strings ended at the correct delimiter.
Rust lifetime names did not swallow later text. Chinese and emoji remained visible.

The C tab's line-comment command made one dirty change; Undo restored its clean
state. Choosing C++ manually changed only that tab's language, and the Swift tab
kept Swift. All five disk files retained their original SHA-256 hashes. The app
quit normally with no remaining unsaved text.

Finder's actual Space key showed **Folivyn · Read-only preview** for the Swift
fixture, with matching source colors and its existing Open with Xcode action.
This Finder invocation was not independently network-denied. A Go fixture at
this checkpoint showed only the system file icon: its dynamic type inherited
`public.data`, not `public.text`. Main-window coloring alone therefore does not
establish Finder routing for the new language types.

The later type-routing correction now also has native Go/Rust Finder evidence;
see [Quick Look validation](quick-look-validation.md). A denied-network Chinese
run checked the Rust tab, its colors, and the translated Language menu containing
all five added languages. Later save changes bring the full suite to 277 passing
tests normally and offline; the following size identifies the earlier checkpoint.

This checkpoint's signed app totals **1,486,776 logical bytes**, **1,512 KiB**
allocated. Main executable SHA-256:
`e40ffd88b2ba62667bc186c5efd7f08222a0e8a77c084f27df6bb3caf124a931`.
Strict nested ad hoc signature verification passes; the bundled MIT license
matches the root file. These measurements precede later file-save changes.

## Reference provenance and remaining scope

Language rules were checked against the [Swift lexical reference](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/lexicalstructure/),
[Rust tokens](https://doc.rust-lang.org/reference/tokens.html) and
[comments](https://doc.rust-lang.org/reference/comments.html), the
[Go specification](https://go.dev/ref/spec), and the
[C++ working draft's string section](https://eel.is/c++draft/lex.string).
Implementations and test fixtures were written independently; no source examples
or editor grammars were copied. This review does not prove worldwide originality.

First-use extension offline behavior, other installed preview providers,
remaining IME/accessibility checks, performance targets, minimum macOS and
distribution gates remain separate from these coloring results.
