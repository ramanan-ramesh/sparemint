# Sparemint architecture

Sparemint tracks what one person spends, by category, with investment holdings and salary
history alongside. This document is the reference for how the code is organised. What the
app must do, and what users need to know to use it, is specified in
[REQUIREMENTS.md](REQUIREMENTS.md); the decisions behind the user-facing behaviour are
recorded in section 13 and the runtime facts that affect usage in section 14.

## 1. Starting point and assumptions

| Topic | Decision |
| --- | --- |
| Scope | Expenses by category. The app is not a set of books: it keeps no account balances, card dues, statements, income, transfers, goals or savings pots (D-16). Earlier versions did; that code is gone and data of those kinds that is still stored is ignored (§12). |
| Investments | One investment domain (`features/investments`): holdings, valuations, dividends. |
| Persistence | Cloud Firestore under `users/{uid}/{collection}/{id}`, signed in with Firebase Auth (e-mail and password, Google). `DocumentStore` loads the user's collections into memory, runs atomic transactions against that copy and writes each commit through as Firestore batches; Firestore's offline persistence keeps the app working without a connection (§14). |
| User | The signed-in Firebase Auth user; its uid scopes every path. |
| State management | `flutter_bloc` cubits that reload when the store reports a change. |
| Source connectors | The checkpoint engine and all cursor strategies are implemented against a `MessageSource` interface. Working sources are pasted messages, CSV statement import and the Android SMS inbox (`SmsInboxSource` over the `sparemint/sms` platform channel, driven by `SmsAutoImporter`). Gmail, IMAP and Android notification connectors need credentials and native code and plug into the same interface. |
| Intelligence | Only deterministic rules, arithmetic and historical aggregates. No LLM, ML or cloud AI of any kind. |

## 2. Layering

```
lib/
  core/                 money, periods, hashing, clock, document store
  features/
    accounts/           bank accounts and credit cards as instruments, bank catalogue (assets/banks)
    events/             event index, accounting rules, aggregates, event processor
    ingestion/          sources, checkpoints, parsing, classification, categorization, inbox
    investments/        holdings, valuations, dividends, performance
    insights/           spending analytics (filters, calculator, saved views), deterministic
                        insight engine, salary history
    home/, profile/     summary screen, income and settings
    */presentation      screens and cubits
  shared/widgets/       store-backed cubit, form sheet, cards, bar chart
  app/                  composition root, theme, navigation shell, sample data
```

Domain and application code is plain Dart and is tested without widgets. Each screen has a
cubit that loads a read model from the services and reloads whenever a store transaction
commits; screens never write to the store directly.

## 3. Strictly separated concepts

| Concept | Stored as | Purpose |
| --- | --- | --- |
| Financial event | `financialEventIndex` (compact), plus the derived lookups `eventAmountIndex` and `eventSourceReferences` that hold fingerprints only | Dedupe, correction and reversal, and the contributions the spending analytics are calculated from (§9). Holds no message text. |
| Financial aggregate | `financialAggregates` | Daily and monthly metrics. The input of Home and of the insight cards. |
| Instrument | `accounts`, `creditCards` | The bank or issuer, last four digits, type and currency that alerts are matched to. No amount of any kind. |
| Waiting transaction | `pendingReviews` | Spending without a certain category. Not counted. |
| Investment | `investments`, `investmentValuations`, `investmentDividends` | Holdings, valuation history and dividend dates. |
| Source checkpoint | `sourceCheckpoints` | Per source and account incremental sync state. |
| Saved insight view | `savedInsightViews` | A named set-up of Insights: section, filters, selection and chart settings. No figures. |

There is no transaction ledger. Raw message bodies are processed in memory and discarded.
What Insights lists behind a figure is the compact index entry of each counted expense:
date, payee, category, tags, account and amount (D-01).

## 4. Accounting model

Every counted event is a `FinancialEventIndexEntry`. `AccountingRules.effectsOf(entry)` is a
pure function that returns linear deltas to the aggregate metrics, and nothing else: no event
changes anything on an account or card. Because the effects are a function of the compact
entry alone, a correction is `reverse(old entry)` followed by `apply(new entry)` inside one
store transaction.

Idempotency: the entry (keyed by its fingerprint) and its effects are written in the same atomic
transaction, and an entry whose status is `applied` is never applied again.

Consistency check: `AggregateAuditor` recomputes every daily and monthly aggregate from the
applied index entries with the same rules and reports any stored total that differs. It is
available under Income and settings and runs in the test suite after categorising, corrections,
skips and re-imports.

| Event | Effect on the totals |
| --- | --- |
| Bank debit, card purchase, card fee, card interest | spending: the total, the category (or each part of a split) and, per month, the merchant |
| Card refund, bank refund | the same, negative |
| Investment contribution or withdrawal | investment metrics; never spending |
| Dividend | cash or reinvested dividend metric |

Aggregates are kept per currency. Nothing is converted between currencies.

## 5. What counts

`EventClassifier` turns a parsed message into one of three dispositions.

| Disposition | When | What is stored |
| --- | --- | --- |
| **count** | A purchase, fee, interest or refund whose category is settled by a rule, whose account or card is one of the user's, whose amount is in that instrument's currency and whose message was classified with high confidence | The index entry, applied to the aggregates, and an entry in the recent-activity cache |
| **ask** | Any other purchase, fee, interest or refund; and an ATM withdrawal, with "Cash spending" suggested | The index entry with status `pendingReview` and a `PendingReviewItem`. Nothing is counted |
| **skip** | A transfer to an own account, a debit that pays a card bill (it names a registered card or is worded as a card bill payment), an investment debit, a payment received on a card, salary and every other credit that is not a refund, a statement notice, and any payee the user chose to always skip | Nothing |

* A user rule for a payee outranks the built-in rules: a category rule counts a debit to that
  payee even where a built-in rule would skip it, and a skip rule drops the payee.
* An item that asks is optional. The user gives it a category (`ReviewService.resolve`), which
  counts it; when the parser left the interpretation open, `ReviewDecision` must also carry the
  chosen bank/card interpretation and, when desired, the registered account or card; skips it
  (`dismiss`, `dismissAll`, `alwaysSkip`), which marks the entry `ignored` so the message is
  not imported again; or leaves it, which changes nothing. The chosen instrument must use the
  amount's currency.
* A counted item can be taken out again (`ReviewService.remove`): its effects are reversed and
  the entry is marked `ignored`.
* What is skipped is not remembered. Reading the same message again gives the same answer.

## 6. Checkpoint-driven ingestion

```
load checkpoint -> fetch new content -> filter OTP / non-financial -> parse -> classify
-> skip what is not spending -> dedupe -> count or queue (one transaction per event)
-> advance checkpoint (only after every outcome is durable)
```

| Source | Cursor |
| --- | --- |
| Gmail | provider history id |
| IMAP | `UIDVALIDITY:lastUid` |
| SMS | UTC timestamp + native message id, with an overlap window |
| Android notifications | event id of pushed notifications |
| Statement import | file fingerprint + per row fingerprint |

* Duplicates are detected by source reference hash, by transaction reference hash, and across
  sources by amount, instrument, direction and a short time window. Only spending and refunds
  are candidates.
* An invalid or expired cursor triggers a bounded resync window; dedupe absorbs the overlap.
* A financial message that cannot be read is counted in the import summary and leaves nothing
  behind.
* OTP and authentication messages are dropped before parsing and nothing about them is stored.
* Waiting items are snapshots of their classification. Because message text is never stored,
  `ReviewService.recheckPending` asks every source to `reread` the messages since the oldest
  waiting item and `IngestionPipeline.recheck` classifies those whose event still waits
  again, keeping the event's fingerprint and sources. It never records a message that has no
  event yet. An item that now counts is applied, one that is now skipped is marked `ignored`,
  and both leave the queue. A bounded second pass catches dependent items. `AppServices.recheckReview`
  triggers it when the SMS inbox is read at start-up, after an SMS import, on commits that
  change accounts, cards or rules, and from **Re-check** in Review.

### Message classification

A message is classified in stages under `ingestion/domain/classification/`; each stage returns
a structured result and is tested by itself. `FinancialMessageParser` turns the result into a
`ParsedEvent`, and `EventClassifier` decides what becomes of it (§5).

| Stage | Component | Result |
| --- | --- | --- |
| Reject | `MessageFilter` | OTPs, offers, reminders, failed, declined, cancelled and merely initiated transactions never enter the pipeline. |
| Normalise | `MessageNormalizer` | Collapsed spaces, kept line breaks, clause boundaries, and a copy with links and payment handles blanked out. |
| Indicators | `FinancialIndicatorExtractor`, `InstitutionMatcher` | Every amount with its role (transaction, balance, credit limit, due, reward), every account and card mention, every action, the institution (alias, signature or sender id) and the reference. |
| Instrument | `InstrumentResolver` | The registered account or card, matched by instrument type, trailing digits and institution together. |
| Direction | `DirectionDetector` | Debit or credit of the user's instrument, from the subject or object of each action. A credit of the other party is ignored; opposite actions on one instrument are a conflict. |
| Nature | `TransactionNatureDetector` | Refund before bill payment before a plain credit; a bank debit towards a credit card is a bill payment. |
| Amount | `PrimaryAmountResolver` | The transaction amount worded with the action, in the currency the message states. |
| Date, payee | `MessageDateExtractor`, `MerchantExtractor` | The transaction date (not the value or due date; a missing year is inferred only when one year fits) and the payee without rails, references, bank names or links. |
| Verdict | `MessageClassifier` -> `ClassificationResult` | Instrument, direction, nature, confidence (high, medium, low), evidence, issues and an alternative type. |

The stages still tell balances, dues, bill payments, transfers and salary apart, although
none of them is tracked: that is how they are kept from being read as spending. A statement
notice is recognised before the stages run and becomes a `ParsedNotice`, which is skipped.

A card that is not called a credit card counts as one only when a registered card matches or the
message corroborates it (available limit, dues, `BLOCK CC`, a payment credited to it). Otherwise
its spending asks. Only a high-confidence result can be counted without the user.

A message whose amount is in another currency than its account or card (`CHF 27.60 spent ...`)
is never converted and never taken as an amount in that currency. It asks until the
user enters the amount that was actually debited or credited; a negative entry records the
opposite direction, such as a refund instead of a purchase.

### Android notification listener limitations

A notification listener only sees notifications posted while it is connected. Notifications
that arrive while the listener is disabled, the app is force-stopped, or the device restricts
background work are lost, and Android offers no historical replay. Sparemint therefore treats
this source as best effort: event ids are deduplicated, the checkpoint records the last
processed event, and statement import or another source is needed to backfill gaps.

## 7. Data that is never stored

Raw emails, SMS bodies, notification payloads, OTP values and full transaction descriptions;
anything about a message that is not spending or could not be read; and any balance, amount
owed, credit limit or statement. A waiting item keeps only amount, merchant, date, payment
source and the suggested category, and is deleted as soon as it is categorised or skipped. An
optional recent-activity cache (30 items) exists for convenience and is never read by
calculations.

## 8. Investments

* A holding tracks units, cost basis (average cost), market value, lifetime contributions and
  withdrawals, realised gains and dividends. Every change of value also writes a valuation.
* Total return = unrealised gain + realised gain + cash dividends. Reinvested dividends enlarge
  the holding without adding contributed capital, so they are part of the return exactly once.
* Holdings are maintained by hand on the holding's screen. Investment debits in bank alerts
  are skipped (§5) and are not applied to a holding.

## 9. Insights

Insights is one destination with three internal sections, **Overview**, **Categories** and
**Tags**, that share one set of filters. Below the analytics, Overview keeps the rule-based
insight cards (§9.5).

### 9.1 Contributions, not a second store

The spending analytics need more than the aggregates of §4 can answer: a scope by tag, any
date range and interval, a filter by account, counts, and the expenses behind a figure. No
fixed set of pre-aggregates covers these combinations, and a new one would have to be
backfilled for everything already counted. The analytics are therefore calculated from the
**contributions**: the applied entries of `financialEventIndex` that are spending or refunds.

* The index already is the compact contribution record: fingerprint, day, amount in minor
  units, currency, category or split, tags, account or card, merchant id and type. It holds
  no message text, and nothing was added to it.
* It is written in the transaction that counts, corrects (`reverse(old)` + `apply(new)`) or
  removes an event, and an applied fingerprint is never applied again. A category or tag
  change is therefore exact for every past period, and a re-imported message cannot
  contribute twice.
* `DocumentStore` holds the index in memory, so opening Insights fetches nothing.
  `AnalyticsRepository` converts it once per change of the index
  (`DocumentStore.revisionOf`), and `AnalyticsService` remembers each answer until the index
  changes, so switching sections or returning to an earlier filter costs nothing.
* The day of a contribution is the day it was counted on (`appliedAggregatePeriod`), which
  keeps the analytics and the aggregates on the same calendar (D-10).

The aggregates stay as they are and remain the input of Home and of the insight cards.

### 9.2 Rules

`SpendingAnalytics` is a pure calculator over the contributions. Every query is about one
currency.

| Rule | Detail |
| --- | --- |
| What counts | Purchases, fees and interest are expenses; refunds offset spending in their category and are not transactions of their own. Income, transfers between own accounts, card bill payments and investment debits never reach the index as spending (§5); investment entries are read only for the "Investing" figures. |
| Scope | `untaggedOnly` (default), `taggedOnly` or `all`. A contribution is in exactly one of the first two. Changing section never changes the scope; the scope is always shown as a chip. |
| Tags | A tag is the lower-cased name; the spelling used last is shown. Selecting tags in the filter limits the analysis to them whatever the scope. The detail of a tag in Tags is that tag by itself and leaves the filter untouched. A contribution with several tags appears under each of them and counts once everywhere else; totals are never sums of tag totals. |
| Categories | A split expense contributes each part to its category and counts as one transaction. Spending without a category is the `unclassified` category and is never dropped; a composition says how much of it there is. |
| Periods | Presets are rolling and resolved against today; a custom range is fixed. The interval defaults to daily up to 31 days, weekly up to 92, monthly up to three years, then quarterly and yearly; an interval is offered when it gives 2 to 62 points. Weeks start on Monday. |
| Comparison | The previous period moves a range that starts on the first of a month by whole months (1 to 20 December against 1 to 20 November) and any other range by its number of days; "same period last year" moves both ends by a year. Intervals are compared position by position. |
| Averages | The monthly average divides by the calendar months of the range, each counted by the share of its days that is covered, and by one month for a shorter range. The direction of a category is the slope of the least-squares line through its intervals. Both are rounded once; sums are integers throughout. |

### 9.3 Mapping of the plan to the code

| Concept | Where |
| --- | --- |
| Analytical contribution | `FinancialEventIndexEntry` read as `SpendingContribution` by `AnalyticsRepository` |
| Update of a contribution | `ReviewService.resolve`, `recategorize`, `splitCategories`, `linkRefund`, `remove` through `FinancialEventProcessor.correct` |
| Filter | `AnalyticsFilter` (range type, fixed dates, interval, scope, categories, tags, accounts, currency, comparison), `DateRange`, `AnalyticsPeriods` |
| Results | `SpendingSummary`, `CategoryBreakdown`, `TrendDataPoint`, `SpendingTimeline`, `OverviewAnalytics`, `CategoryAnalytics`, `CategoryComparison`, `TagSummary`, `TagAnalytics`, `PeriodInspection` |
| Use cases | `AnalyticsService`: `overview`, `spendingTimeline`, `categoryBreakdown`, `categoryAnalytics` (summary and trend), `categoryComparison`, `tagSummaries`, `tagAnalytics`, `inspectPeriod`. `SavedViewService`: `views`, `save`, `update`, `delete` |
| Saved view | `SavedInsightView` holding an `InsightsView` (section, filter, selection, `ChartConfiguration` per `InsightChart`), in `savedInsightViews` |
| State | `InsightsCubit`, a `StoreCubit` like the other destinations: `selectSection`, `setFilter`, `resetFilters`, `selectCategory`, `setComparedCategories`, `selectTag`, `configureChart`, `inspectPeriod`, `applySavedView`, `saveView`, `updateSavedView`, `deleteSavedView` |
| Charts | `SeriesChart` (columns, lines, stacked columns), `DonutChart`, `RankedBars` in `insights/presentation/charts.dart`, drawn with `CustomPainter` like the existing `BarChart`; no chart package is used |

### 9.4 Presentation

* Widgets draw what `InsightsData` holds and calculate nothing. What is persisted as a view
  (`InsightsView`) is separate from what is merely being looked at (search text, a selected
  interval), which stays in the widgets.
* A figure that failed to reload stays on screen with a notice and a retry; an empty range,
  an empty app and a failed first load each have their own state.
* Layout follows the width Insights is given (`InsightsScreen.sidebarFrom`, `DashboardGrid`): one column
  with filters in a bottom sheet below 600 px, two columns to 1040 px, and from there a
  filter panel that stays open with two or three columns beside it. Categories shows the list
  next to the detail from 760 px. There is one cubit and one set of figures for all of them.
* A chart states its content in a semantics label, shows the tapped interval in words above
  it, and pairs every donut with names, amounts and shares.
* A listed expense opens the form Review uses (`ReviewActions.recategorize`), so categories
  and tags are corrected in one place.
* Strings are English literals, as everywhere in the app: there is no localisation layer.

### 9.5 Insight cards

Every insight is a pure function in `InsightRules` and carries its formula and evidence.
Month comparisons use complete periods only. Spending change and category trend leave out
tagged spending, so a trip does not read as a trend.

| Insight | Rule |
| --- | --- |
| Spending change | last complete month vs the month before, at least 5 %, untagged spending |
| Category trend | category total strictly higher in each of three months, at least 10 % overall, untagged spending |
| Salary change | latest revision vs the previous one |
| Spending vs salary | average monthly spending after vs before the revision, compared with the salary change |
| Investment return | value at month end - value at month start - contributions + withdrawals + cash dividends |
| Recurring expense | merchant total within 10 % of its three-month average in every month |

## 10. Navigation

Four primary destinations: Home, Review, Insights, Accounts. Insights switches between
Overview, Categories and Tags with a segmented control of its own; the primary navigation is
not involved, and on wide windows Insights uses the full width while the other destinations
stay in a 720 px column. Accounts consolidates bank
accounts, credit cards and investments. Bank accounts and cards are drawn as cards
(`FinancialInstrumentPreview`) in a wallet; `InstrumentSetupCubit` drives their step-by-step
setup and editing. A full account or card number exists only inside
`SensitiveIdentifierInput`, which validates it (`BankAccountNumber`, `CardNumber`) and hands
on an `InstrumentIdentifier` holding the last four digits and a masked form. Salary history, sources, rules and the data-handling
principles are opened from the app bar. Review is an inbox of transactions without a category:
categorised and skipped items leave it, and the "recently categorised" list below it is the
capped convenience cache from section 7.

## 11. Git workflow

* `main` has a linear history in which every commit after the scaffold is one squash commit
  of a `feature/*`, `bugfix/*`, `docs/*` or `chore/*` branch. There are no merge commits and
  no direct commits on `main`.
* Branches are landed with `git squash-merge <branch>` after they contain the latest `main`.
  The squash commit lists the branch's commits and carries `Squashed-branch:` and
  `Squashed-tip:` trailers. Branches are kept, so their individual commits remain the
  detailed history of each feature and fix.
* Versioned hooks (`.githooks`, enabled through `.gitconfig`), `tool/git/check-main-history.sh`
  and the `main history` CI workflow enforce this. On GitHub, squash merging only and a
  "require linear history" rule on `main` complete it.
* `main` originally used `--no-ff` merges; it was rewritten once into squash commits with
  identical trees. The original graph is kept in the tag `archive/main-merge-history`.

[CONTRIBUTING.md](../CONTRIBUTING.md) has the commands and the full list of checks.

## 12. Open decisions

* **Accounts.** Users sign in with Firebase Auth (e-mail and password, or Google on Android
  and web) before anything else is shown. Password accounts must verify their e-mail first:
  `AuthGate` shows `VerifyEmailScreen` until `AuthUser.needsVerification` is false, and the
  security rules require the `email_verified` token claim. `FirebaseAuthService` refreshes the
  ID token once a reload reports the address verified, before it publishes the user, so the
  session never reads with a stale token. Each account's data lives under its own uid.
  Firebase's one-account-per-e-mail setting merges a Google sign-in into a verified password
  account; otherwise `account-exists-with-different-credential` becomes a
  `linkRequired` failure and the pending Google credential is linked after the password
  sign-in. Adding a method from the profile links it too, so the uid and data never move.
  `GoogleAuthFlow` hides the platform picker (`google_sign_in` on Android, popup on web) so
  tests can substitute an emulator token. Legacy anonymous users remain usable and are asked
  to add a method in the profile.
* **Source connectors.** Gmail (history id), IMAP (UIDVALIDITY and UID) and the Android
  notification listener need OAuth credentials, platform permissions and native code. They
  implement `MessageSource`; the engine, cursor handling and tests exist.
* **Statement files.** Statements are imported by pasting CSV. A file picker needs a plugin.
* **Message formats.** The parser covers common Indian bank, card and UPI alert formats.
  Unknown formats are reported as unreadable rather than guessed; new formats, institutions
  and aliases are added as rules in the classification stages and
  `FinancialMessageParser.version` is bumped.
* **Thresholds.** The matching windows (15 minutes across sources, 36 hours for day-only
  sources) and insight thresholds are constants that may need tuning with real data.
* **Reversing investment events.** Corrections reverse aggregates. Holding state (units, cost
  basis) is not reversed automatically.
* **Data of earlier versions.** Nothing is migrated or deleted. Fields that are no longer
  modelled (balances, amounts owed, limits, billing cycles, card links, goal and transfer
  references) are ignored when a document is read and dropped when it is next written.
  Collections that are no longer loaded (`creditCardStatements`, `processingFailures`, goals
  and savings) stay in Firestore untouched. Events of types that no longer exist read as
  `unknown` and have no effect; metrics under `Metrics.retiredPrefixes` are left alone by the
  consistency check; waiting items that are not spending are dropped at the next re-check; a
  rule that named a type instead of a category becomes a skip rule. Checkpoints record the
  parser version that produced them, which is the hook for reprocessing when parsing rules
  change.
* **Data management.** There is no export, backup, restore or reset in the app (see
  REQUIREMENTS §6).
* **Manual entries.** "Add expense" records INR only; other currencies arrive only through
  imports.
* **Currencies.** Accounts, cards and holdings can be created in INR, USD, EUR or GBP. The
  parser reads amounts in about forty currencies; an amount in another currency than its
  account or card is entered by the user in Review (§6).

## 13. Decision records

Each record states the decision, why it was taken and what it means for someone using the
app. The product-level summary is REQUIREMENTS §3.

| ID | Decision | Rationale | Consequence for usage |
| --- | --- | --- | --- |
| D-01 | No transaction ledger: events are kept as compact `FinancialEventIndexEntry` fingerprints and daily and monthly `FinancialAggregate`s (§3). | Privacy and bounded storage; every analytic needs only totals and the compact entries. | No ledger screen and no message text. Insights lists the counted expenses behind a category, a tag or an interval with date, payee, category, tags, account and amount, and each can be corrected there. |
| D-02 | Raw message text is processed in memory and discarded; a message that cannot be read leaves nothing behind (§6, §7). | Messages contain personal data and OTPs. | An unreadable message has to be pasted or imported again to retry. |
| D-03 | Classification, categorisation and insights are explicit rules (`FinancialMessageParser`, `Categorizer`, `EventClassifier`, `InsightRules`). | Explainable, testable, offline, no service. | Every result comes from a rule. Unknown formats and payees are never guessed. |
| D-04 | Spending is counted without the user only when every rule was certain (§5); otherwise it waits in Review, uncounted, for as long as the user likes. | The app tracks spending by category and is not a ledger that must balance, so nothing has to be accounted for; and a silent wrong guess is worse than a question. | Unknown payees, spending on instruments that were not added, cards of unknown kind, foreign-currency amounts, withdrawn cash and unclear messages wait for a category. Leaving or skipping them is always possible. |
| D-05 | `AccountingRules.effectsOf` is the single source of truth for what counts as spending (§4), and `EventClassifier` for what is not spending and is dropped (§5). | Avoid double counting across cards, transfers and investments. | Card bills, own transfers, investment debits and money received are never counted and never asked about; refunds offset spending; withdrawn cash counts only when the user says so. |
| D-06 | Instruments are matched by instrument type and trailing digits from the message; an institution the message names must not contradict the registered one, and is required when fewer than four digits or none are shown. The digits alone never decide. | The instrument is a fact of the source. | Spending on an account or card that was added with correct last 4 digits is categorised by rule; two instruments with the same digits are told apart by their bank; spending on any other instrument waits in Review. |
| D-07 | User decisions can become user rules that outrank built-in rules: a category for a payee, or that a payee is always skipped. | Less work over time. | Rules are listed and deletable in Income and settings; deleting a rule does not reprocess past events. |
| D-08 | Cloud Firestore (project `sparemint-57320`) with Firebase Auth (e-mail and password, Google); each user's data lives under `users/{uid}` and security rules allow only that user, once their e-mail is verified (§14). | Durable storage with offline support on Android, Windows and web, and the same data on every device the user signs in on. Verification proves the user owns the address before it holds data or receives a merged Google sign-in. | Google sign-in is unavailable on Windows. A new password account opens only after its e-mail link is followed. Losing access to every sign-in method loses access to the data. |
| D-09 | Money is integer minor units per currency; aggregates are per currency; no conversion. | Exact arithmetic, no rate service. | Totals in different currencies are shown separately. A card purchase abroad is recorded with the amount the user enters from the statement, not with a converted one. Currency of an account, card or holding is fixed at creation. |
| D-10 | The reporting calendar uses the device's UTC offset captured at start-up (`AppServices.localOffset`). | One consistent calendar for aggregates and message times. | After a time-zone or daylight-saving change, restart the app. Events already recorded keep their day. |
| D-11 | Comparisons use complete periods only. | A running month compared with a full one gives false alarms. | Month-over-month insights appear only after a month ends. |
| D-13 | Salary history is append-only. | A permanent record makes revision comparisons trustworthy. | Mistakes are corrected by adding a new revision. |
| D-14 | Corrections are `reverse(old)` + `apply(new)` of the compact entry in one transaction; investment holding state is not reverted. | Exact without a ledger. | Category changes, splits, tags and "Do not count this" are offered for recent items in Review and for any counted expense listed in Insights; refund links for recent items; investment mistakes are fixed on the holding itself. |
| D-15 | Every source has a checkpoint advanced only after all outcomes are durable; every message and statement row has a fingerprint. | Imports must be idempotent and resumable. | Re-pasting or re-importing is always safe; skipped items stay skipped. |
| D-16 | Accounts and cards carry no amounts, and no event has an effect on them. Balances, amounts owed, credit limits, billing cycles, statements, bill-payment and transfer reconciliation, income totals, goals and savings pots were removed. | Tracking expenses by category needs none of them, and keeping them right required every transaction to be accounted for. | Setting up an account or card asks only for the bank or issuer, the number and the type. Nothing shows what an account holds or what a card owes. |
| D-17 | The spending analytics are calculated from the compact index entries, in memory, and each answer is kept until the index changes (§9.1). No aggregate per scope, tag or account is stored. | Scope, tags, accounts, any range and interval and the expenses behind a figure cannot be answered from a fixed set of pre-aggregates; a new aggregate would need a backfill of everything already counted and a second place to keep consistent. | Insights works for everything counted so far, on any filter, and stays exact after a category or tag is changed. |
| D-18 | A tag is a grouping of its own. Tagged spending is left out of Overview, Categories, the spending-change and category-trend insights unless the scope says otherwise, and is analysed under its tag. | A trip or a one-off purchase would otherwise distort the everyday trend of its categories. | Everyday figures stay comparable from month to month; a trip has its own total, categories and timeline. Home still shows everything that was spent. |

## 14. Runtime, storage and time

### Storage

* `main.dart` initialises Firebase (`lib/firebase_options.dart`, generated by
  `flutterfire configure`) and enables Firestore persistence with an unlimited cache.
  `SparemintRoot` shows the sign-in screen until a user is signed in and verified
  (`AuthGate`), then opens `DocumentStore` on `Collections(uid).all` for that user
  (`openUserSession` in `lib/app/session.dart`, shared with the integration tests) and builds
  the app on it. Signing out or switching user disposes the session.
  All collections are loaded into memory; reads are served from memory.
* The accounting rules need transactions that query collections and read their own writes,
  which Firestore client transactions cannot do (and they fail offline). Transactions
  therefore run one at a time against the in-memory copy and are atomic there (NFR-REL-1).
* A commit is applied in memory and written as Firestore `WriteBatch`es of at most 500
  writes without waiting for the server. Each batch is atomic; a commit larger than one batch
  (only bulk imports) is split into several. Firestore's persistence stores the batches on the
  device immediately and uploads them when a connection is available; `flush()` waits for
  the server's acknowledgement.
* Every batch also rewrites the marker document `users/{uid}/meta/commit`. The next batch is
  submitted only after the marker shows the previous one in the local cache, because some
  platform plugins (Android) pass concurrent batches to the native SDK in any order.
* `users/{uid}` itself is the profile document written by `UserProfileRepository`: `email`,
  `displayName`, `emailVerified`, `signInMethods` (`password`, `google`), `createdAt` and
  `lastSignInAt`. It is updated whenever a usable user's methods or sign-in time change.
* `firestore.rules` lets a user read and write `users/{their uid}` and its sub-collections
  only when their token has `email_verified` (or they are a legacy anonymous user). The
  profile may hold only the fields above and its `email` must match the token.
* Physical location: the Firestore database (`asia-south1`) and Firestore's local cache on
  the device (IndexedDB on the web).

### Time

* Instants are stored in UTC. Day, month and year keys (`yyyy-MM-dd`, `yyyy-MM`, `yyyy`) are
  computed with the reporting offset captured at start-up.
* Message dates are read day-first. A date without a time is noon local time, or the receipt
  time when it is the same day. Dates more than one day ahead of, or more than 400 days
  before, the receipt time are replaced by the receipt time. Statement rows are not subject
  to this limit.

### Limits and constants that users notice

| Constant | Value | Where |
| --- | --- | --- |
| Recently categorised list | 30 items | `RecentActivity.capacity` |
| Pasted messages kept in memory for the re-check | 50 | `PushMessageSource._rereadCacheSize` |
| Statement files remembered per account | 24 fingerprints (rows are deduplicated regardless) | `StatementImportSource._rememberedFiles` |
| Resync window after an invalid cursor | 30 days | `MessageSource.resyncWindow` |
| Cross-source / date-only windows | 15 min / 36 h | `IngestionPipeline` |
| How far before the oldest waiting item the re-check reads | 2 days | `ReviewService.recheckLeeway` |
| Default range and scope of Insights | last 6 months, untagged spending | `AnalyticsFilter` |
| Points in a chart | at most 62 | `AnalyticsPeriods.maxPoints` |
| Categories compared at once | 5 (the 3 largest until chosen) | `CategoryComparison.maxCategories`, `InsightsCubit.defaultCompared` |
| Slices of a composition | 7, the rest as "Other categories" | `CategoryBreakdown.condensed` |
| Insights layouts | one column below 600 px, three from 1100 px, filter panel from 1040 px | `DashboardGrid`, `InsightsScreen.sidebarFrom` |
| Navigation rail | width >= 840 px | `app.dart` |
| Default currency | INR | `Money.defaultCurrency` |

### Reload behaviour

Screens are `StoreCubit`s that reload after a store commit. Commits arriving in a burst, such
as a statement import, are coalesced into one reload per screen.
