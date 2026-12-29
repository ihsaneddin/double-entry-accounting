# Changes

## 3.0.0

Entry and Amount share a configurable reference StoreModel with optional number and description. Set `config.models.reference.metadata_base_class` to override the nested type. Existing JSON objects load without migration. Callers that require a Hash should use `reference_metadata&.as_json`.

Use `accounting_attachment_target` to link existing records to multiple Entries and Amounts. Each owner can have multiple targets. Both participants have generated through readers, independent callbacks and scoped Rails and Grape readers. Upgrade existing attachment tables with `accounting:attachment_targets`. Existing evidence and business references are preserved.

Declare `accounting_amount_reference` for a line's own business reference. The direct collection is `accounting_amounts`. Use `accounting_amounts_through_entries` for the lines of a referenced Entry. Existing rebuild hosts need the nullable Amount reference columns described in the README.

Use `accounting_attachments`, `accounting_attachments_attributes=` and `accounting_attachment_callback` on attachment owners. Accounting leaves host file associations and callbacks untouched. Attachment routes and stored records are unchanged.

Entry readers load the complete recorded movement separately from editable lines. Reference effects preserve positional and keyword arguments. A reversal that needs approval can be built without posting. A successful `reverse!` records a posted opposite movement.

Read live figures on the Amount relation. A prepared movement Statement retains the declared selection, figures and consumer details together. The trade host shows how to attribute a payment and its correction to the same purchases when their causal references differ.

Participant declarations configure lookups, builders and committed events independently. Rails and Grape readers select by direct Book ownership, Entry reference or Attachment ownership. Grape mounts support registered subclasses and independent host lookups. The configured Sidekiq worker class supplies the base for BookAccount refresh jobs.

The rebuilt engine uses Book, Account, BookAccount, Entry, Amount, Attachment and Statement. AccountDefinition supplies defaults from configured YAML. The engine includes installation generators, date-range balances, closing restrictions, retained statements, host extension hooks and optional Rails, Grape and Sidekiq integration.

Account defaults identify a concrete account class and may set `contra`. The five account families define their normal balance direction. BookAccount applies the account direction to debits and credits. A Book supplies a reporting period, independent closing restrictions and the currency for valuing each line. Amounts retain the original value and currency. Generated associations select local, descendant or whole-tree records. Trial balance returns the numeric difference for that selection.

Entry uses `date` for the accounting period. Each Entry class defines `posted_states`. Unposted entries can retain unfinished amounts. Posting validates both sides and every surviving amount. The current Entry state determines whether balances include its amounts. Lifecycle timestamps live in typed metadata and remain independent of that selection.

Hosts can choose default posted states and BookAccount types at initialization. Entry and Book subclasses can specialize those choices. Participant declarations supply a parent Book and retained reference or owner details. Grape mounts use the configured prefix and Plugins callback namespace.

This is a new installation schema. Earlier installations need an explicit data conversion.
