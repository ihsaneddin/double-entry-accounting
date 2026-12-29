# Accounting for Rails

Accounting records complete double-entry movements in PostgreSQL. An Account is reusable. Its BookAccount holds the balance for one Book. The same Cash account can participate in two Books without sharing their balances.

## Install in a new host

This branch supports Rails 7.2 through 8.x. It requires the refreshed Plugins `v2.0.0` tag at `d28ade5`. If an existing bundle still pins `0fbbcc8`, refresh the Plugins lock and verify its revision. The optional `PLUGINS_PATH` override is for local development.

```ruby
gem "plugins", git: "https://github.com/ihsaneddin/rails-engine-plugins.git", tag: "v2.0.0"
gem "state_machines-activerecord", git: "https://github.com/ihsaneddin/state_machines-activerecord.git", branch: "rails-7-0-fiber-fix"
gem "accounting", git: "https://github.com/ihsaneddin/double-entry-accounting.git", tag: "v3.0.0-rails-8"
```

```sh
bin/rails generate accounting:install
bin/rails generate accounting:config
bin/rails db:migrate
```

Use `--uuid` on the installation generator when participants use UUID primary keys. The default is bigint. Restart the host after migrating. The Account callback reads the YAML selected by `Accounting.config.models.account.definitions_path`. The config generator gives the host its own editable copy. Without that generator the packaged defaults apply.

Each top-level key under `accounts` identifies one configured default. The builder adds missing keys. An existing Account keeps its identity, name, classification and metadata when YAML changes or a key disappears. A manually created Account can omit the key. Names and codes may repeat. Choose the default chart before starting the application. Hosts with their own provisioning can supply a block to `default_accounts_builder` or set it to nil.

```yaml
accounts:
  cash:
    name: Cash
    type: Accounting::Accounts::Asset
    code: "1000"
  capital:
    name: Capital
    type: Accounting::Accounts::Equity
  accumulated_depreciation:
    name: Accumulated depreciation
    type: Accounting::Accounts::Asset
    contra: true
```

## Account classes and balances

`Accounting::Account.types` returns the five accounting classes. Asset and Expense are debit-normal. Liability, Equity and Revenue are credit-normal. Use an existing family for a new account. To specialize behavior, subclass that family or one of its descendants. The family supplies its category and normal side. The engine rejects a sixth direct subclass of `Accounting::Account` before generating relations. A bare Account cannot be saved or supplied as a YAML default.

```ruby
cash = Accounting::Accounts::Asset.new(name: "Cash")
equipment = Accounting::Accounts::Asset.new(name: "Equipment")
cash.class.family       # Accounting::Accounts::Asset
equipment.class.family  # Accounting::Accounts::Asset
```

Renaming Equipment to Machinery changes its label. Its accounting type remains Asset. If a host needs additional behavior, it can define a Machine subclass under Asset. Rails stores the concrete class in `type` for reloading. `Accounting::Machine.family` still returns `Accounting::Accounts::Asset`.

For a complete selection, the signed family totals satisfy assets plus expenses minus liabilities, equity and revenue equals the trial difference. Count an account once through its family. Adding the Machine total again would double-count part of Assets. A zero difference alone cannot establish that a purchase was classified correctly.

Each Account carries its own `contra` flag. Its effective credit direction is `normal_credit_balance ^ contra`. The amount side always records the actual posting. A credit of 20 to accumulated depreciation gives that contra asset a positive balance of 20. With equipment of 100, the asset family has a net balance of 80. An ordinary cash account overdrawn by 20 has a balance of −20 and remains an ordinary asset.

Use `position.balance` for one BookAccount and `north.account_assets.balance` for net assets in North. The generated collection uses its owner and preserves filters such as `north.account_assets.where(code: "1000").balance`. An account's type is fixed after creation. Its contra flag is fixed once it participates in a Book.

`Accounting.config.set_default_book { Current.department.book }` lets the host resolve a Book at use time. A fixed Book is also accepted. The Entry default and `Accounting::Accounts::Asset.balance` use the same configuration. Explicit books and generated collections take precedence. With no default, supply a Book explicitly. No query implicitly combines every Book.

## Record and correct a movement

```ruby
north = Accounting::Book.create!(name: "North", currency: "MYR")
cash = Accounting::Account.find_by!(definition_key: "cash")
capital = Accounting::Account.find_by!(definition_key: "capital")
day = Date.new(2026, 2, 1)

entry = north.entries.build(date: day, description: "Capital contribution")
first = entry.debit(cash, "40.25")
entry.debit(cash, "40.25")
entry.credit(capital, "80.50")
entry.accounting_attachments.build(metadata: {note: "Contribution approval"})
first.accounting_attachments.build(metadata: {note: "First deposit"})
entry.save!

position = north.book_accounts.find_by!(account: cash)
position.balance(to: day)                      # 80.50
position.cached_balance(from: day, to: day)    # 80.50
entry.reverse!(date: day.next_day)
position.balance                               # 0
```

The Entry's `date` is its accounting day. It defaults to `Date.current`. Period selection, closing restrictions, cache invalidation and reversals use that day. `created_at` records creation. `metadata.posted_at` records when the Entry most recently entered the literal `posted` state, including creation in that state. Neither timestamp determines the accounting period.

With the default configuration an ordinary Entry starts in the posted state and must pass posting validation on its first save. To keep unfinished work, build with `state: "pending"` or give a host subclass its own initial state. A saved unposted Entry still belongs to one Book and obeys its closing restrictions. A line can await its account, side, value or conversion. The draft has no effect on balances.

```ruby
revenue = Accounting::Account.find_by!(definition_key: "revenue")
receivable = Accounting::Account.find_by!(definition_key: "accounts_receivable")
sale = north.entries.create!(state: "pending")
sale.debit(cash, 80)
sale.credit(revenue, 100)
sale.save!
sale.post                    # false, the other 20 is missing
sale.debit(receivable, 20)
sale.post!                   # Cash +80, Receivables +20, Revenue +100

collection = north.entries.build
collection.debit(cash, 20)
collection.credit(receivable, 20)
collection.save!             # Cash +20, Receivables −20, Revenue unchanged
```

Posting checks every surviving line, including unchanged lines from earlier saves. Each needs an account in the same Book, a side, and positive original and book values. Both sides must be present and their totals must agree in the Book's currency. A failed transition leaves the saved state and balances intact. Correct the draft and retry the event.

A reversal is a separate movement with the original amounts on opposite sides. `entry.reverse!` saves it only when the class starts in a posted state. For a voucher that requires approval, use `opposite = entry.build_reversal(date: day)`, save the draft if needed and apply the voucher's own approval event. The original continues to count until the opposite movement posts. Both paths require a persisted, posted original and use its recorded amounts. The host decides when a correction is warranted. Reversing a journal movement does not refund a payment.

### Extend the posting workflow

Each Entry class declares which states count toward balances. The default is `[:posted]`. Define a named subclass in the host's `lib/accounting` directory. For example, the host can count verified entries and record the verification time independently.

```ruby
module Accounting
  class ReviewedEntry < Entry
    module Verification
      extend ActiveSupport::Concern

      included do
        attribute :verified_at, :datetime
      end
    end

    define_metadata_class patch_store_model_class!(
      base: store_model_klass_of(:metadata), mod: Verification, name: :VerificationMetadata
    )
    self.posted_states += [:verified]

    state_machine :state, initial: :reviewing do
      event :verify do
        transition reviewing: :verified
      end
    end

    before_state_transition to: :verified do
      metadata.verified_at = Time.current
    end
  end
end

movement = north.entry_reviewed_entries.build
movement.debit(cash, 10)
movement.credit(capital, 10)
movement.save!
movement.verify!
movement.posted?      # true
movement.verified?    # true
movement.metadata.verified_at  # time of verification
movement.metadata.posted_at    # nil
```

A guard taking both a positional splat and keyword options, such as `|*documents, approved:|`, requires the Plugins SmartSend fix. Rails 7 uses the refreshed v1.2.0 revision `4372237`. Rails 8 uses the refreshed v2.0.0 tag at `d28ade5`, which includes the dispatch fix and the shared engine behavior.

Use state names as symbols. `north.entries.posted` includes every posted subclass. To select just the literal state, use `with_state(:posted)` or `state?(:posted)`. Transitions publish the declared state name, such as `state.verified`. If the host maps that name to a different stored value, the event carries the stored value in `state`.

An Entry that goes directly from `reviewing` to `verified` counts even when `posted_at` is absent. Moving a previously posted Entry back to review preserves its posting timestamp and excludes it from balances. The Plugins accessor `entry.posted_at` reads the same typed metadata exposed to the existing presenters.

Use `entry.posted?` to ask whether the proposed state counts toward balances. During validation, `entry.posted_in_database?` tests the state loaded from storage. The [expense claim](spec/support/expense_claim.rb) uses the latter in its validation and destruction callbacks to protect an approved movement. A host that permits corrections in an open Book can use another policy. A host Amount can declare a rule such as `validates :accounting_attachments, presence: true, if: :entry_posted?`. When approval proposes a posted state, its validation checks that rule even for unchanged lines. Only a successful save changes the amounts included in balance calculations. Rails and Grape expose `posted` alongside the state and timestamp.

Set `config.models.entry.posted_states` in `Accounting.setup` before Rails loads the models. The default is `[:posted]`. Only include states shared by the family there. The state machine still declares the initial state, transitions and stored values.

Plugins gives each subclass its own copy. Use `self.posted_states += [:verified]` in the subclass to extend the inherited set. A class that counts only approvals can use `setup { self.posted_states = [:approved] }` alongside its state machine. A state mapped to the stored value `"A"` still uses the name `:approved` in this declaration. Changing the configuration after classes load takes effect on the next load.

Treat those declarations as application code. Move an entry between states through its events. Changing the meaning of an existing stored state in a deployment requires migrating its historical records first. For a new approval workflow, introduce a new state and use the approval event to validate existing drafts.

### Record amounts

Use a persisted Book and persisted Accounts. Build through `north.entries`, supply a Book explicitly or configure the default. Each Amount accepts `account` or `account_id`. The Book supplies the scope when saving the complete Entry. Nested `amounts_attributes`, `debit_amounts_attributes` and `credit_amounts_attributes` use the same relationships. For posting, values must be positive, with equal debit and credit totals in the Book's unit. Use decimal strings or BigDecimal for exact values. A credit-normal account computes credits less debits.

An Entry response shows its complete recorded movement. Rails and Grape preload `recorded_amounts` separately because a search on `amounts` may load only the matching lines. Authorize the whole Entry before presenting it. For permission to see only certain lines, return the scoped Amount resource. A book's reporting period belongs to the loaded Book instance. When several reads must use the current period, fetch the Book once at the request boundary and pass those bounds to each read and background refresh.

Edit a complete movement through its Entry. Direct collection readers and nested writers share the same Amount instances. For example, in a two-line movement you can edit a debit through its side and the credit through the complete collection.

```ruby
movement = north.entries.find(movement.id)
movement.debit_amounts.first.amount = 13
movement.amounts.detect(&:credit?).amount = 13
movement.save!
```

Use `movement.debit_amounts.total` and `movement.credit_amounts.total` to see the proposed totals in the Book's currency. Both include unsaved edits and omit lines marked for removal. A sale for 100 can debit Cash for 80 and Accounts Receivable for 20. Removing the receivable leaves 80 against 100. The Entry cannot be saved until the sides agree again. Account balances still reflect the recorded amounts until the edit is saved.

A separate query, grouping or explicit date range reads stored amounts. The complete collection loads when needed to keep direct edits together. For a list of Entries with their positions, preload `amounts: :book_account` once. Use the side or subclass reader to access the matching records. A separately executed query such as `Accounting::Amount.where(...)` returns independent records. To edit a line identified by a query, use `entry.amounts.find(id)` or a nested writer on the Entry.

The Book sets the unit in which debits and credits must agree. A Book with entries keeps its currency. If the currency changes while you prepare the first entry, reload the Book and rebuild the movement with the correct valuations. Entry currency defaults to the Book's currency and supplies the default for its Amounts. Before posting a line in another currency, supply the original `amount` and its value in the Book's currency as `book_amount`. Changing the original currency or a foreign amount requires an explicit new valuation before posting. Assigning the same rounded value again is valid. The host is responsible for valuation and rounding. The engine never looks up a rate. Reversal preserves both values.

```ruby
exchange = north.entries.build(date: day, currency: "USD")
exchange.debit(cash, "10", book_amount: "45")
exchange.credit(Accounting::Account.find_by!(definition_key: "accounts_receivable"), "45", currency: "MYR")
exchange.save!
```

Edit an open movement through its Entry, including amounts marked for destruction. Reload stale records before applying a new decision. A reversal is a separate, complete movement with the opposite sides. Override `reverse_into(reversal)` on an Amount subclass to build its counterpart on that Entry. Supplying the same reference twice can legitimately produce two Entries. The host owns any decision to accept a particular external instruction just once.

```ruby
north.update!(closings: [{through: day}, {from: day + 5, through: day + 8}])
```

A Book's local closures apply throughout its subtree. `team.closed_on?(day)` checks the team, its parent and all higher Books. The original and proposed accounting dates must both be open, including on deletion. Endpoints are inclusive. Removing one Book's restriction leaves other applicable restrictions in place. An independently dated reversal can be recorded in an open period.

A persisted Book cannot be destroyed. This holds before its first Entry, after detaching or reassigning it, and when it has always been a root. A parent determines reporting membership. Removing a parent changes that membership and leaves the Book intact. Removing children through the parent collection would bypass the child's rules. To change reporting membership, save the child with the intended parent. The move is rejected if an ancestor would gain or lose entries in a range it closed. A common ancestor keeps the same entries. Moving a Book leaves its direct entries, statements, period, currency and access rules intact. The hierarchy reports current membership. Retain a Statement when a historical selection must survive later regrouping.

The reporting collections select existing Books. Use `child.update!(parent: new_parent)` to change the hierarchy. To transfer direct ownership, save the Book with its new owner. A host with Books or referenced Entries cannot be destroyed while those links exist, even if its reader hides some records. An unkeyed reference can change through its Entry on an open date. A keyed Entry keeps its reference. Cancel an unfinished movement through its Entry or the host's declared cancellation effect.

Configured Accounts keep their identity across initialization. An unused manual Account can be removed. A BookAccount persists with its local settings after its last line is removed. A retained Statement persists independently of its live selection. Participant, chart and position collections reject removals that would silently unlink records or delete joins. Remove an Attachment individually with `entry.accounting_attachments.destroy(document)` or through nested attributes. Bulk clearing skips lifecycle callbacks and is rejected. A host can reject destruction of a particular document, including when its Entry or Amount is removed.

Models are the write boundary. Edit the complete Entry. A filtered preload may omit lines, so reload the whole Entry before applying a correction. On stored entries, use nested removal or mark a line for destruction and save the Entry. Clearing stored lines in bulk is rejected. Bulk SQL and validation-skipping writes bypass the model contract and are unsupported. The database enforces required keys, pair uniqueness and line constraints. Cross-row balancing, period restrictions and cache maintenance require the model lifecycle.

## Read balances and retain evidence

```ruby
north.update!(period: {from: day.beginning_of_month, to: day.end_of_month})
position.reload.balance
position.balance(from: nil, to: day)
north.trial_balance.zero?
north.subtree_book_accounts.trial_balance
north.descendant_entries.where(date: day)
north.book_accounts.balances
rows = position.each_amount_with_balance(from: day, to: day.next_day).map do |line, balance|
  {amount_id: line.id, balance: balance}
end
statement = north.statements.create!(number: "S-001", data: {rows: rows})
statement.reload.data
```

Each omitted date uses the corresponding inclusive bound of the Book's stored period. An explicit `nil` leaves that boundary open. With an empty period the default range covers all history. Use `position.amounts.posted.during(from: day, to: day.next_day)` to select the posted lines in an interval. `amounts.total` adds the selected Book values without applying signs. `position.balance` uses the Account family's `normal_credit_balance ^ contra` decision to subtract posted debits from credits or credits from debits. The BookAccount views and JSON presenters render `account.increases_on_credit?` as the `normal_side` label. A running balance starts with `position.balance_before(from)` and includes earlier movements. Closing restrictions govern writes.

`trial_balance` returns the decimal difference between debits and credits in the selected range. A zero result establishes arithmetic equality only. Use `book_accounts.balances` to read each position and its signed balance. Account families calculate their totals independently and subtract contra balances. The caller chooses the fields of any retained report.

`entries`, `book_accounts` and `statements` are local to the Book. The generated `descendant_` collections exclude the Book itself. The `subtree_` collections include it. A shared Account retains a distinct position in each Book. The selecting Book supplies one period to the entire report, including family totals. A single position can default to a narrower interval. Its cache uses the resolved dates. For defaults shared with queued refreshes and running balances, specialize the position’s `period`. Use `north.descendant_account_assets.balance` or `north.subtree_account_assets.balance` to select that family across Books. A shared Account appears once in the family and each selected BookAccount contributes separately. Combined totals reject incompatible Book currencies. Read `north.subtree_book_accounts.balances` for separate position values.

```ruby
north.amounts.posted.joins(:entry).group("accounting_entries.date", :side).total
north.amounts.posted.group(:side).having("sum(book_amount) > 100").total
```

A joined selection counts each Amount once in each group. Two different Amounts of the same value both contribute. A limit selects occurrences before the grouped calculation.

## Statements and their consumers

Read current figures from the selected Amounts. Prepare a Statement when someone needs a document that can be retained and reproduced. Saving a Statement does not issue an invoice, receive a payment, reserve purchases for billing, close the Book or send a message.

The Book keeps the record. A Statement may also identify the consumer for whom it was prepared. An internal statement can have no consumer. Use a host subclass to require a consumer for a particular statement family. A customer can receive statements from several Books without owning any of their Accounts. Mail recipients, readers with permission to open the document and the subjects of its contents can differ.

```ruby
# The host supplies buyer.trade_amounts(book) and the two statement subclasses
# shown in spec/support/trade.rb.
period = {from: day.beginning_of_month, to: day}
lines = buyer.trade_amounts(north)
lines.with_running_balance(normal_side: :credit, **period).offset(10).limit(10).each do |line|
  puts [line.entry.date, line.side, line.book_amount, line.running_balance].join(" ")
end
lines.movement_totals(normal_side: :credit, **period)

bill = buyer.accounting_statement_selected_purchases.build(book: north, number: "B-01")
bill.prepare(purchase_ids: selected_ids, **period)
bill.save!
buyer.accounting_statements.find(bill.id)
north.statements.find(bill.id)
```

The [trade host](spec/support/trade.rb) records the buyer and purchase in the host Entry's metadata. It selects the affected receivable and advance positions. The [PaymentCore host](spec/integration/payment_core.rb) uses each successful charge component as the cause of one application. Counting the wrapper again would duplicate the receipt. A payment without an allocation supplies no answer about a subset of purchases.

A customer advance and a receivable can both affect the account history. Applying the advance releases the liability and reduces that receivable. Only the latter belongs in the order amount due. Use `buyer.charged_purchases(north, through: day)` for the example picker and `buyer.trade_amounts(north, purchase_ids: ids)` for the selected order movements. The example validates the submitted IDs against the charged purchases on creation. The host must independently restrict the records the caller may use.

The reference identifies what caused the movement. The application identifies which purchase and buyer it affects. When a purchase changes hands, the earlier amounts stay with their original buyer. The trade subclass preserves that application on a correction even when it has a separate reference or none. The base engine cannot infer the economic subject from a composition key or a causal reference alone.

### Reading live movements

`with_running_balance` returns a read-only Active Record relation of posted Amounts. Its running balance includes earlier movements, even when a later search or page omits them. Journal order uses the accounting date, Entry ID and Amount ID. Apply the consumer, Book and financial selection before the running calculation. Apply a display filter or pagination to the resulting relation. Use `position.amounts_with_balance` for an individual BookAccount.

`movement_totals` returns the amount brought forward, period debits and credits and the resulting balance in one grouped database query over the selection. Each live call reads the journal as it stands when executed. Use `prepare` when rows and totals must describe one revision. Saving keeps that document reproducible.

The [Rails and Grape host](spec/requests/history_spec.rb) uses the registered Amount resource, the host's authorized Book and the current consumer. The [Statistic example](spec/integration/statistic.rb) measures the filtered relation after removing the page limit and offset. Supply `STATISTIC_LIB` pointing at the host's lib directory when running `bin/test --package spec/integration/statistic.rb`. The host chooses its measures. Labels, card layout and navigation belong to its frontend.

The `amounts` block runs on the statement and returns a relation. Arguments to `prepare` other than the two dates arrive as a selection hash. An optional `selection` block declares the criteria the document retains and passes to `amounts`. Return only the necessary values. The selected-purchase example retains the purchase IDs even when all movements precede the period. Without the block, only the amounts selector receives the extra arguments. The host determines which occurrences matter, including how to identify applications of receipts or credits. Scope the candidates to the consumer and authorized Book before accepting submitted identifiers. Accounting intersects the result with the direct Book, reads posted occurrences once in journal order, and uses the Book valuation. Use the full selection before applying display pagination. A range uses the Book period by default. An explicit nil removes that bound. Earlier selected occurrences supply the amount brought forward. Credits increase a credit-positive presentation. Choose `"debit"` for the other direction. The convention leaves the Account's normal side and contra rules intact.

Use `prepare` on a new record. Repeating it reads the current selection. A retained record keeps the selected figures, dates, rows and details. Retrieve it by identity for a repeat copy. The direct consumer and Book cannot change after preparation without preparing again. A movement statement captures consumer details during preparation. Changing the prepared figures, criteria or addressee before saving invalidates the document. Prepare again to use new facts. A plain Statement takes consumer details on creation. The base Statement also accepts host-prepared data for representations other than a movement history.

The participant supplies `api`, `metadata`, `builders.statement`, `defaults.statement.book` and `events.statement`. Use `accounting_statement_callback` for rules before commit. `consumer_instance` follows the ordinary alternative installed by Plugins, for example `Accounting::Statement.includes(:consumer_of_buyer)`. A retained link blocks destruction of its consumer. Applications with existing Accounting tables must add the nullable polymorphic consumer reference and index with their host key type. The install generator supplies them on a fresh installation.

## Extend the host

Declare `accounting_entity` on a Book owner and `accounting_reference` on a source. Each can be used independently. A reference can affect several Entries. Entry and Amount each declare `accounting_attachable`. An Attachment belongs to one owner. Plugins supplies the typed paths for eager loading and the type-aware reader.

```ruby
class Department < ApplicationRecord
  accounting_entity parent_book: -> { company.book }
end

class Contribution < ApplicationRecord
  accounting_reference metadata: -> { {number: number} }
end

Accounting::Attachment.includes(owner_of_entry: :book, owner_of_amount: :book_account)
```

A new Book uses its owner's configured parent when it has no explicit parent. A change of reference copies the participant's declared details into `entry.metadata.reference_metadata`. A change of attachment owner copies `accounting_attachable` details into `attachment.metadata.owner_metadata`. Renaming the participant leaves the stored details unchanged.

A host can select a BookAccount subclass for new participation. Configure `config.models.book.book_account_type` with a class name for all Books, or set `self.book_account_type = "Accounting::ManagedPosition"` on one Book subclass. Validation uses the existing Book and Account pair when present. A new candidate stays unsaved until the Entry writes its amounts. A change in the default class never creates a second position for an existing pair. To prepare a position before the first Entry, use `book.book_accounts.create!(account: cash)`. That collection uses the Book's selected subclass. Rails can construct a base join through `book.accounts << cash` or `cash.books << book`. A Book that requires a specialized position rejects an incompatible join.

The six roles supply `build_accounting_book`, `build_accounting_entry`, `build_accounting_amount`, `build_accounting_statement`, `build_accounting_attachment` and `build_accounting_target_attachment`. The standard builders return unsaved records. Build a referenced Amount with `build_accounting_amount(entry: entry, **attributes)` to include it in the complete movement. A host can choose a specialization through its generated association. Pass the attributes hash to `build` so the model sees explicit choices before it resolves defaults. On a new Book or Entry the model uses the participant already assigned at construction. An explicit Book or Book ID wins over the reference default, which wins over the configured engine default. Changing the reference later does not rewrite the movement.

Save the Book before saving an Entry, including a pending one. Saving a Book, Account, or reference leaves independently prepared Entries, Statements and positions unsaved. For example, closing a Book with a prepared sale leaves that sale in memory. An explicit save of the sale checks the closing and the proposed BookAccounts. Entry saves its own Amounts as a unit. Nested attachments follow their owner.

```ruby
class Contribution < ApplicationRecord
  accounting_reference do
    api do
      path "contributions"
      finder { |key| find_by!(number: key) }
    end
    builders do
      entry { |attributes| accounting_entry_receipts.build(attributes) }
    end
    defaults do
      entry do
        book { department.book }
        description { number }
      end
    end
    events do
      entry do
        created { |receipt| record_receipt(receipt) }
      end
    end
  end
end

receipt = contribution.build_accounting_entry(description: "Cash received")
```

Here the host supplies the Receipt subclass, the department and the `record_receipt` handler. Explicit attributes override the configured builder defaults. Building does not post the movement. Saving a posted Entry still requires a balanced set of amounts.

Use `accounting_book_callback`, `accounting_entry_callback`, `accounting_amount_callback`, `accounting_statement_callback`, `accounting_attachment_callback` or `accounting_target_attachment_callback` for a rule that runs during the model lifecycle, such as validation. The participant's event handlers run after commit. The shared event vocabulary includes `created`, `updated`, `saved` and `destroyed`. A Book rejects destruction before any paths are removed, so its subscribers never receive a successful destruction event. A successful creation publishes both `created` and `saved`. A rollback publishes neither.

Each write selects its recipients when saved. A later unsaved reassignment cannot redirect an earlier event. The Plugins payload carries the applicable `accounting_entity`, `accounting_reference`, `accounting_amount_reference`, `accounting_statement_consumer`, `accounting_attachable` or `accounting_attachment_target`. The `object` remains the live model instance. For two updates inside one transaction the live object can already reflect the second update when the first event arrives. Use `event[:changes]` on the Plugins bus for the facts of that save. The [subscriber example](spec/models/ownership_spec.rb) exercises both changes in order.

| Declaration | Event groups | How the subscriber finds the recipient |
| --- | --- | --- |
| `accounting_entity` | Book, Entry, Amount, BookAccount, Statement | The direct Book's owner, including for manual Entries |
| `accounting_reference` | Entry, Amount | The Entry's optional reference |
| `accounting_amount_reference` | Amount | The optional reference of this line alone |
| `accounting_attachable` | Attachment | The individual Attachment's owner |
| `accounting_attachment_target` | Attachment | The linked record, if present |

A parent Book can include a child's Entries in a report. That selection leaves the child Book's owner responsible for its events. When one participant supplies both the Book and the reference, its two event declarations apply independently.

`accounting_attachable` defines `accounting_attachments` and `accounting_attachments_attributes=`. A host's own `attachments` association, nested writer and callback remain independent. Existing Ruby callers should use the prefixed names. The HTTP resource remains `attachments`.

Generated collections keep the model family in their name. For example, a host can have a Book, an Entry and an Attachment each declaring `purchase`. Their collections are `accounting_book_purchases`, `accounting_entry_purchases` and `accounting_attachment_purchases`. A caller that accepts a model class can ask that class for the association name. For example, `project.public_send(entry_class.entry_relation_name_on_accounting_reference).build` builds the chosen type with its reference set.

| Selection on a host playing both roles | Relationship |
| --- | --- |
| `accounting_entries`, `accounting_amounts_through_entries` | Entries that reference the host and all their lines |
| `accounting_amounts` | Only lines that reference the host directly |
| `accounting_attachments` | Supporting material owned by the host |
| `accounting_entries_through_books`, `accounting_amounts_through_books` | Movements recorded in the host's directly owned Books, including manual Entries |
| `accounting_statements` | Statements prepared for this consumer |
| `accounting_book_accounts_through_books`, `accounting_statements_through_books` | Positions and retained Statements of those Books |

### Linking participants to Entries and Amounts

An Attachment belongs to one owner and can identify one persisted target. The join supports many targets per owner and many owners per target. The owner and target are both polymorphic. `accounting_attachable` supplies the owner side. Declare `accounting_attachment_target` on each kind of related record. A class can participate on either or both sides. Evidence without a target remains valid.

```ruby
class User < ApplicationRecord
  accounting_attachment_target metadata: proc { {name: name} }
end

class Accounting::Debtor < Accounting::Attachment
  validates :target, presence: true
end

class Accounting::Approver < Accounting::Attachment
  validates :target, presence: true
end

line = entry.debit(receivables, 100, reference: invoice)
line.accounting_attachment_debtors.build(target: customer)
line.accounting_attachment_approvers.build(target: approver)
entry.credit(revenue, 100)
entry.save!

line.accounting_attached_users
customer.accounting_target_attachments
customer.accounting_target_attachment_debtors
customer.accounting_amounts_through_attachments
customer.accounting_entries_through_attachments
Accounting::Attachment.includes(:owner_of_amount, :target_of_user)
```

Both directions support typed eager loading. When several roles identify the same record, the through reader returns it once. The individual Attachment records preserve the roles. Use the link class to select a role before calculating a balance. For a receivables BookAccount called `position` in an authorized Book, the following query excludes lines the person only approved.

```ruby
debt = customer.accounting_amounts_through_attachments.merge(Accounting::Debtor.all)
rows = position.amounts.where(id: debt.select(:id))
rows.net_movement(normal_side: :debit)
```

A link identifies a participant. To split a monetary value between parties, record separate Amounts. An Amount reference can still identify the invoice. Assigning a target captures its declared details in `target_metadata`. Use `accounting_target_attachment_callback` for target rules and `events.attachment` for committed changes. The target cannot be destroyed while still linked. To remove a single link, destroy that Attachment through its owner. This preserves the target and any other links.

A reversal carries the Amount reference. The host chooses which roles also apply to a correction. The [participant example](spec/models/attachment_target_spec.rb) carries the debtor through `reverse_into` and leaves the original approval with the original line.

### Entry and Amount references

An order can identify the whole movement while a payment and invoice identify its individual lines. These are independent, optional polymorphic references. The host chooses the accounts and the references. For example, recording a collection against an outstanding invoice could use these declarations and this entry.

```ruby
class Order < ApplicationRecord
  accounting_reference metadata: proc { {number: number, description: "Order"} }
end

class SaleInvoice < ApplicationRecord
  accounting_amount_reference metadata: proc { {number: number, description: "Invoice"} }
end

class PaymentEntry < ApplicationRecord
  accounting_amount_reference metadata: proc { {number: number, description: "Payment"} }
end

entry = order.build_accounting_entry(book: book)
payment_line = entry.debit(cash, 25, reference: payment_entry)
entry.credit(receivables, 25, reference: sale_invoice)
entry.save!
```

The order sees both lines through `accounting_amounts_through_entries`. The invoice and payment each see their own line through `accounting_amounts`. Both decorators can be declared on one class. A changed line reference copies its declared metadata to `line.metadata.reference_metadata`. A reversal carries each line reference to its counterpart. Supporting documents remain on their original owners.

Both `entry.reference_metadata` and `payment_line.reference_metadata` use the same StoreModel. The default `Accounting::Attributes::Reference` provides optional string fields `number` and `description`. The reference decorator supplies their values. A later change to the source record leaves the saved details unchanged. Clearing the association clears its details. A manual line without a reference has no reference metadata.

#### Configuring the shared reference type

Declare a host class in a Rails autoload path and configure its name before the accounting models load. Both Entry and Amount use it, including their subclasses that inherit the standard metadata. The outer Entry and Amount metadata classes remain independently configurable.

```ruby
# app/models/journal_reference.rb
class JournalReference < Accounting::Attributes::Reference
  attribute :branch_code, :string
end

# config/initializers/accounting.rb
Accounting.setup do |config|
  config.models.reference.metadata_base_class = "JournalReference"
end
```

A participant can now declare `metadata: proc { {number: number, branch_code: branch.code} }` on either reference decorator. Nested validation runs when saving the accounting record. Keep older rows in mind before requiring a new attribute.

Existing reference objects stay in the same JSON column. Use `details.number` for a declared field and `details.as_json` where a caller previously consumed a Hash. Undeclared keys survive serialization. Older payloads missing a declared field return nil for that field. A host presenter can select the fields it publishes without branching on the reference class. The default readers do not expose arbitrary host metadata.

A reference can cause an Entry in another owner's Book. Reading that Entry's Amounts introduces no reference on the Amount. Use the Book or position to choose a currency and period before calculating a balance. A host may already declare a matching scoped association. The corresponding Rails and Grape readers use that association. Scope each exposed collection and configure the host access policy.

Place named subclasses under the host's Accounting namespace in its lib directory. Rails loads these with the engine. The registered model families contribute their own associations. Build records through the chosen class or its generated association. Changing the stored type on an instance cannot switch its class. Use distinct names within a family and distinct resource paths for resources mounted in the same namespace. The subtype supplies its participant-facing name through `entry_name`, `book_name` or `attachment_name`. For example, declaring `self.entry_name = "journal_voucher"` inside an Entry subclass gives the reference an `accounting_entry_journal_vouchers` collection. Code that needs the association name can ask the subclass for `entry_relation_name_on_accounting_reference`. The base `accounting_entries` collection still includes every subtype. An Amount subclass can declare the Plugins trait `debit` or `credit` to fix its side. Metadata base classes are configurable under `Accounting.config.models`. Use Plugins subscribers on the model buses, for example `Accounting.config.bus.subscribe(:accounting_entry, :created) { |event| ... }`. A Receipt subclass publishes both `created` and `receipt_created` on the Entry bus. Notifications run in process after commit. The payload's `object` is live. Use `changes` from each save and the transition's `previous_state` and `state` when multiple writes share a transaction. A subscriber exception can propagate after the write has committed. A subscriber needing guaranteed delivery must arrange durable delivery in the host.

### Let several business events act on the same Entry

An Invoice remains an Invoice. The host uses `accounting_reference` to name the movements it can cause, define their amounts and choose when to create, revise, transition or remove one. An Entry can still stand alone.

The [working Invoice host](spec/integration/payment_core.rb) declares a `sale` with four possible amounts. This is the settlement part of its `effects` collection.

```ruby
settle do
  entry :sale
  amounts %i[cash income]
  event :post
  callbacks do
    paid do
      name :after_update
      condition { saved_change_to_state? && paid? }
    end
  end
end
```

| Trigger in this host | Effect on the sale |
| --- | --- |
| Create a draft | Create a pending Entry with receivable and revenue lines. |
| Edit the draft or receive part of the price | Update the same Entry. Cash equals receipts, receivable equals the outstanding price and revenue equals the full price. |
| Receive another installment while still partially paid | A callback on the new receipt resolves its Invoice and applies the same revision. |
| Pay in full | Keep cash and revenue, remove the receivable and invoke the Entry's `post` event. |
| Cancel a draft or unpaid Invoice | Destroy just the named sale. |
| Void a partially paid Invoice | Post cash against a refund obligation for the amount received. |

The last row assumes money remains to be refunded. The example supplies no policy for voiding a zero-receipt sale. Posting an empty or zero-valued movement fails. The host defines cancellation, receipts, account selection and the accounting date. Here the Entry keeps its draft date and the Book can close that date before settlement.

* `entries` names a movement within one reference. Its `attributes` initialize the Entry through the participant's builder. An effect may supply its own `attributes` for a revision. `accounting_entry_for(:sale)` looks up only this reference's sale. A second create conflicts and updating a missing sale raises. Unnamed entries remain independent.
* The optional `amounts` list selects the managed lines for that effect. Each definition supplies an account, a debit or credit value and an optional condition. A deselected or false line is removed. Omitting the list leaves the composition alone. Surviving lines retain their IDs and attachments. Unnamed lines and keys outside the definition are untouched.
* `action` defaults to `:update`. Use `:create` to start a movement or `:destroy` to remove it. An optional `event` invokes the selected Entry class's state machine with the configured `arguments`. The Entry validates the movement and the Book enforces closing restrictions.
* A named effect generates a callable method such as `invoice.apply_accounting_revise`. The [expense claim](spec/support/expense_claim.rb) shows remote approval and revision with caller input. Before-commit callbacks on the same database connection can roll back both writes together. A subscriber observing a committed change cannot undo that commit.
* A manual Entry can use `assign_amounts` directly. Supply a hash keyed by occurrence with `account`, `side` and `amount` for a new line. Use `nil` to mark one for destruction. Save or transition the Entry to persist the composition.

The installer adds nullable `reference_key` and `composition_key` columns and scoped unique indexes. Existing installations need the same schema changes before using this code. Do not infer keys from values, accounts or row order.

## Optional readers and cache refresh

Set `Accounting.config.enabled_api` to `:action_controller` for HTML and JSON or `:grape` for Grape. Mount `Accounting::Engine` in the host. The default mount scopes index and show to entries, book accounts and statements under `/books/:book_id`. The host can mount individual Grape resources with `.draw`, select a registered subclass and supply a query scope and presenter. For a different namespace without `:book_id`, provide a `default_query_scope` block on `Accounting::Grape::Base.draw` to select the permitted records for every mounted reader. Rails uses Plugins `api_resource` with Alba. Grape uses `grape_api_resource` with Grape entities. Collections are unpaginated by default. With a host paginator loaded, Plugins handles requests for a page or page size using the configured Rails or Grape parameters (by default `page` and `per_page`). The disposable host uses Pagy. Each Rails and Grape reader accepts `search`, `filter`, `sort` and the existing `order_by`. Each HTML index includes a search form.

For example, `/books/42/entries?search=Sale&filter[date_lteq]=2026-03-01&sort=date%20desc` finds matching Entries in that Book through March 1, newest first. Filters also work without a search term. Use `filter[amounts_book_account_account_name_eq]=Cash` to select Entries touching Cash. Each matching Entry still shows both sides. Sort Entries by their own fields. One Entry can have several Amounts with different values. The reader ignores an Amount sort on an Entry collection. Use `sort[]=date%20desc&sort[]=id%20asc` for multiple sort keys. The generic text alias belongs to `search`. Use concrete attributes in `filter`.

All seven model families use Plugins `generic_search`. Start with the association that answers the question.

```ruby
book.entries.generic_search("Sale", {"date_lteq" => Date.current}, "date desc")
book.subtree_amounts.posted.generic_search("Cash").total
book.book_accounts.generic_search("Cash").balances
```

For direct Ruby queries, Plugins adds SQL `DISTINCT`. PostgreSQL requires joined sort fields to appear in the selected columns. Where the join follows only one Account per position, use `book.book_accounts.generic_search("", {}, "account_name asc").distinct(false)`. The BookAccount readers already do this. The same rule applies to `book.amounts.generic_search("", {}, "book_account_account_name asc").distinct(false)`. Keep duplicate elimination on joins to collections such as attachments.

An Entry resolves the presenter for each Amount through that Amount's `api_resource` or `grape_api_resource` for the active context. A host can specialize one Amount subclass while other lines keep the defaults. The nested presenter receives the current user and resource context.

The engine also draws these read-only collections and their members. Append `/:id` for a member.

| Collection | Selection |
| --- | --- |
| `/entities/:entity_type/:entity_id/books` | Books directly owned by this entity |
| `/entities/:entity_type/:entity_id/books/:book_id/entries` | Entries of the selected Book within that ownership. The same path supports `book_accounts` and `statements` in place of `entries`. |
| `/consumers/:consumer_type/:consumer_id/statements` | Retained statements for this consumer within host access |
| `/references/:reference_type/:reference_id/entries` | Entries caused by this reference across Books allowed by the host |
| `/amount_references/:amount_reference_type/:amount_reference_id/amounts` | Lines directly referencing this participant |
| `/attachment_targets/:attachment_target_type/:attachment_target_id/attachments` | Links pointing to this participant, independent of its owned attachments |
| `/attachables/:attachable_type/:attachable_id/attachments` | Evidence belonging to that particular owner. The default presenter exposes only ID and creation time. |

Each role accepts a type or API path from its registered class. The role's `api.finder` receives the identifier. For the Contribution above, `/references/contributions/C100/entries` looks up contribution number C100. Set `api { enabled false }` inside a declaration to disable that role's lookup. The host must restrict the records a caller can read, including references spanning multiple Books.

The host's `default_query_scope` applies alongside the requested Book or participant for both index and show. A mount serving several model families can use `query.klass` to select the applicable restriction. For example, `Accounting::Grape::Base.draw(books: {entries: {show: false}, statements: false})` mounts the Entry list and BookAccount readers without the Entry detail or Statement routes.

A custom `Accounting::Grape::Base.draw` mounts Book readers by default. Select `entities: true`, `references: true`, `amount_references: true`, `consumers: true`, `attachment_targets: true` or `attachables: true` for the other groups. A host can also mount one group independently. This mount takes its reference from the authenticated actor.

```ruby
mount Accounting::Grape::Reference::Base.draw(namespace: "mine") {
  helpers do
    def reference_type
      "contributions"
    end

    def reference_id
      current_user.contribution_number
    end
  end
}
```

The host supplies `contribution_number` and its access policy. Grape draws registered subtype readers using the model's declared resource name. A Book's `receipts` reader selects the Receipt subclass, while `entries` reads the family. Rails uses the family readers.

Set `config.grape_api.prefix` before drawing the routes. Plugins endpoint callbacks use the `resources` namespace with `books`, `entries`, `amounts`, `book_accounts`, `statements` or `attachments`. Host presenters receive request parameters in `locals`, together with the authenticated `current_user` and the resource context. Select the fields to expose explicitly.

Access is disabled by default. The host configures authentication, authorization and any additional row restrictions. The authentication block returns the current actor. `Accounting.config.api.authorize` runs in controller context with access to `current_user`, `model_class_constant`, `action_name` and `params`. `Accounting.config.grape_api.authorize` runs in endpoint context and receives the action and subject, by default `:read` and the resource model class. Check both the requested resource and the permitted Book in the host policy.

`position.period_balance` uses the displayed period's two endpoints, including an open endpoint. The Rails and Grape readers use it for both lists and individual records. A host can give direct `balance` and `cached_balance` calls a different default range. The period figure measures movement within the period. Each running balance also includes earlier movements.

`Accounting.config.models.book_account.balance_caching` accepts a block, Proc or Method receiving the position, a lazy calculation and options. The default uses Rails.cache, both range endpoints and the current participation revision. Open transactions read directly. With a Sidekiq worker running, `position.refresh_cached_balance_later(from: day)` queues a refresh only after commit. Set queue options, lifecycle callbacks and optional queue registration under `Accounting.config.sidekiq` before boot. Its `worker_class` names the base class for `Accounting::BookAccountWorker`. A host can subclass `Accounting::Worker` to supply job context and keep the engine's balance refresh action. The worker checks the position against its Book and uses the date bounds selected at enqueue time. Hosts using tenant switching must restore their context before lookup and clear it in the ensure callback or worker middleware. No scheduler is required.

## Verification and migration

Run `bundle install`, then `bundle exec rspec` or `bin/test` with PostgreSQL tools on PATH as a non-root user. Run a single file with `bundle exec rspec spec/models/entry_state_spec.rb`. RSpec Rails loads a disposable host, Factory Bot supplies the records and Database Cleaner truncates the private test database between examples so real commits remain observable. `bin/test --package` builds, unpacks and loads the gem through a separate bundle. Set `ACCOUNTING_UUID=1` for UUIDs. The runner creates and removes its own socket-only cluster. Run `bin/test --package --reload` to check Book hierarchies and host subclasses across two Rails reloads.

For the separate Invoice check, point `PAYMENT_CORE_PATH` at a compatible local PaymentCore checkout and run `bin/test --package spec/integration/payment_core.rb` with bigint keys. Rails 7 uses PaymentCore's existing Invoice events and a host cancellation event. The Rails 8 checkout at `e9538cc` has no Invoice state column, so the disposable host adds the column and defines its transitions. The package has no runtime dependency on PaymentCore.

The standard suite uses Sidekiq's test adapter. Run `bin/test --package --redis` separately with `redis-server` on PATH to exercise queue registration, balance refresh and shutdown with embedded Sidekiq. The check starts a disposable Redis instance with TCP disabled.

The refreshed 3.0.0 tags keep the same gem version. Update the locked Git revision. For an existing `accounting_attachments` table without target columns, run `bin/rails generate accounting:attachment_targets` (add `--uuid` for UUID targets) and migrate before enabling target writes. Existing evidence keeps its owner and has no target. Fresh installations already include these columns. Rolling back the migration after links have been written drops their target identities.

For hosts on the earlier 3.0.0 rebuild without Amount references, add a nullable polymorphic reference with `add_reference :accounting_amounts, :reference, polymorphic: true, type: :bigint` in a host migration before loading this release. Use `:uuid` for UUID participants. Leave historical line references empty unless a source record identifies that exact line. Change Entry reference readers from `accounting_amounts` to `accounting_amounts_through_entries`, including the corresponding subtype readers.

The installer targets empty Accounting storage. For an earlier installation, preserve the original history and map each owning unit to a Book, each shared classification to a concrete Account preserving its class and contra flag, and each individual signed occurrence to a debit or credit in a complete Entry. Compare balances, debit and credit totals and retained documents against the original before switching any reader. Import completed movements through their Entry so posting checks run. Keep unfinished records in unposted states. This package performs no historical conversion.
