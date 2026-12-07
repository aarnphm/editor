# Garden frontmatter

Markdown notes under `~/workspace/garden/content/**/*.md` attach a `garden_frontmatter` LSP client beside Markdown Oxide. It reuses the installed `yaml-language-server` with a local JSON schema. Blink receives key, value, and nested-property completions through its existing LSP source. `K` displays the field documentation, including its owning Garden source when known. YAML syntax and schema errors appear through normal Neovim diagnostics.

Value suggestions open after `:`, a space, or an opening quote, and refresh as you type. This includes `pageLayout`, its aliases, booleans, and nested enum fields. Accepting a key also opens the value menu. Quoted choices preserve paired quotes. Blink uses the Garden client for LSP completion inside frontmatter so edits use YAML string syntax.

`settings.heading-toggle` completes as an optional boolean. Set it to `false` to keep heading sections open, including `layout: newspaper`. Omitted or `true` preserves heading toggles.

`flashcards.default` completes as an optional boolean. Set `flashcards: {default: true}` to render a companion deck at `/<slug>` and the source note at `/<slug>/source`. Leaving the setting absent or setting it to `false` keeps the source at `/<slug>` and the study page at `/<slug>/flashcards`.

`maintenance.chain` completes component references (`chainring` and `ospw`), `status` (`active`, `backup`, `retired`), `wax`, `waxKit.name`, `waxKit.url`, and `cycles` with optional start, end, reasoning and distance. Component histories accept an `id` for those references. Chain `range` entries record actual use, including rotations; close the last range while a chain is a backup, retaining its past mileage. Distances are numeric miles; null lubricant and distance values are valid.

Provider sync recalculates maintenance distances from cached Strava `Ride` and `VirtualRide` activities. On the Cog setup, virtual distance counts for chains, wax cycles, OSPW, bottom brackets, chainrings, saddles and service mileage. Tires, tubes, wheelsets and brake pads count `Ride` only. Virtual miles are a usage estimate from the riding app. Each component, chain, tire/tube and service record needs a `bikeId` matching the activity's `gearId`; cycles inherit their chain's ID. Soloist is `b18037537`, Speedmax is `b18595115`. `maintenance.defaultVirtualRideBikeId` defaults unassigned virtual rides to the specified bike (Soloist: `b18037537`). Explicit Strava bike assignments always win, including a later reassignment; this fallback does not write to Strava. Omit it or set it to null to exclude unassigned virtual rides. Unassigned outdoor rides remain excluded, and missing or invalid record IDs stop automatic updates. Overlap checks compare records on the same bike. Dates use local `YYYY-MM-DD`; stored miles have two decimal places. Recalculation reflects ride corrections, bike reassignments and removals from the cache while preserving other frontmatter. Edit bike IDs and usage dates to control attribution. A cycle counts only rides inside both its dates and the chain's actual usage ranges, so a backup's fresh cycle stays at zero until its next usage range. New tires and wax cycles own their shared changeover day. Multi-day overlaps with rides remain unresolved (`null`).

Front and rear tire ranges include both endpoint dates. If a tire ends on the day its replacement starts, assign that day's rides to the new tire. The mileage reconciliation enforces this rule; schema validation checks the fields and their types. Overlaps spanning several days still need corrected dates.

`dropcap` completes `garamond`, `ebgaramond`, `goudy`, `yinit`, `dezs`, `procedural`, each Initialis share as `procedural-<seed>`, and `none`. Any other `procedural-<seed>` suffix is valid and lands on a preset. `false` also disables the initial. `separator` completes `grapevine` and `alembic`; omit it for no ornament. Both apply on `layout: newspaper`.

`directory` and `embeddings` complete directory wikilinks. `directory` names the embeddings folder for `layout: latent` (`[[embeddings]]` when omitted). `embeddings` is the PDF queue on `content/embeddings/index.md` and the latent page scope: neighbours outside those folders stay visible and grey. An empty list selects nothing.

`layout`, `pageLayout`, and `folderLayout` include `university`. The `university` block on a course home completes `summary`, `inferred`, `instructors`, and `term`. `summary` and `term` are strings; `inferred` is a boolean; `instructors` is a list of names. Missing summary and term values fall back to the page description and the semester derived from its date. The schema follows `UniversityCourse.tsx` and keeps additional metadata allowed.

`description` and `abstract` support Markdown links (`[label](https://example.org/page#section)`), wikilinks, authored HTML, and LaTeX. Descriptions retain complete link destinations and authored length. Search, feeds, and social previews receive readable link labels.

Book, movie, and place entries keep Aaron's own writing in their bodies. `details` stores catalogue facts such as edition, film, or visitor information; `external` stores the primary reference URL, and `reference_links` stores additional URLs as a list. These keys complete from the generated schema and remain available to Bases.

`aliases` and `alias` both accept a single string, a comma-separated string, or a YAML list. Garden and the completion index use `aliases` first when it is non-null, then fall back to `alias`. An empty `aliases` list takes precedence too.

`tags` values complete from existing notes' frontmatter tags and inline hashtags. Scalar, comma-separated, block-list, and flow-list forms are supported, including hierarchical tags. Each suggestion reports how many notes use it. The Markdown parser excludes code and links when collecting inline tags.

Type `[[` inside a frontmatter value to complete a note or attachment target. Suggestions also match note titles and aliases. `[[note#` completes headings, and `[[#` completes the current note's headings. Completions retain link aliases, existing closing brackets, surrounding text, and list punctuation. A plain value beginning with a wikilink becomes a quoted YAML string when accepted.

The completion index loads asynchronously on the first Garden note and stays in memory. A disk cache under `$XDG_CACHE_HOME/nvim/garden-frontmatter` (default `~/.cache/nvim/garden-frontmatter`) reuses parsed records across Neovim sessions. Every scan hashes the current note contents; changed notes are reparsed even when their size and modification time are unchanged. Changes to the indexer or Garden dependency lockfile invalidate the cache. Missing, corrupt, and unwritable caches fall back to parsing. Saving a note refreshes its record and the disk cache. Use `:GardenFrontmatterIndex` to rescan after external file changes. It reads notes without saving them or adding authored values to the schema.

The server sees only the opening YAML block. Its text keeps the original line and column positions. Markdown body text is excluded, and completion and hover requests outside the block return no result. Formatting, sorting code actions, and renaming are disabled for this client.

Saving writes the current buffer immediately. Conform then runs the frontmatter updater as an in-process `nvim-nio` task, followed by the configured Markdown formatters, and persists the final result in one follow-up write. The task awaits `yq` asynchronously and uses the timestamp captured at the initial save. Changes made while processing is running cause its result to be discarded. Tag notes, flashcard exclusions, and frontmatter toggles keep their existing rules. The `bigfile` filetype runs only the frontmatter updater.

Use `:GardenFrontmatter` to jump into the frontmatter. If the note has none, the command inserts an empty fenced block above the body. It does not write the file.

Use `:GardenFrontmatterSchema` after changing the Garden's metadata contract. It regenerates `schemas/garden-frontmatter.json` and reattaches the frontmatter clients for open notes. Generation needs Node and the Garden's already installed `typescript` and `js-yaml` packages. The runtime tag and link index uses Node with the Garden's installed `js-yaml`, `unified`, `remark-parse`, and `remark-frontmatter` packages. The YAML server is already managed by Mason here. No packages are installed by these helpers.

The generator reads the transformer declarations and alias lists, direct frontmatter reads across Quartz, layout-specific SCSS, and authored top-level property names. Parser-specific overrides describe the raw YAML shapes for university courses, course resources, study records, citation settings, and triathlon records. The raw and normalized types can differ, so check those overrides when a parser changes. Authored values never enter the generated schema. Additional properties and null placeholders remain allowed.

Run the checks from this Neovim config directory:

```sh
node scripts/garden_frontmatter_schema.mjs
node scripts/check_garden_frontmatter_schema.mjs
node scripts/check_garden_frontmatter_index.mjs
NVIM_APPNAME=nvim nvim --headless -u NONE -l scripts/check_garden_frontmatter.lua
NVIM_APPNAME=nvim nvim --headless '+lua dofile("scripts/check_garden_frontmatter_blink.lua")'
NVIM_APPNAME=nvim nvim --headless '+lua dofile("scripts/check_async_frontmatter.lua")' +qa!
```

The schema check validates existing Garden frontmatter without writing notes. The index check uses the actual Markdown and YAML parsers against temporary fixtures. The headless integration check uses the real language server to exercise completions, nested choices, tag and link edits, Unicode, hover, diagnostic positions, fence changes, path boundaries, insertion, and schema refresh. The Blink check types into unsaved buffers using the normal config startup path and accepts automatic key, value, tag, and link suggestions. Completion fixtures are never saved. The asynchronous save check writes temporary copies with the real `yq` and `oxfmt` executables, delays `yq`, and verifies responsiveness, concurrent edits, rapid saves, metadata rules, and YAML failures.

Cold-index completion checks allow 35 seconds for the indexer’s existing 30-second process deadline and LSP delivery. Other Blink completion checks retain a 10-second deadline measured with the monotonic clock. An empty or invalidated disk cache requires a full Markdown parse, including large notes such as `are.na.md`, and can outlast the ordinary completion deadline.
