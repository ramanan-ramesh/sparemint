# Sparemint architecture

Sparemint is a personal finance companion covering expenses, income, goals, savings,
investments and source reconciliation. This document is the implementation proposal for the
"Goals, Savings, Investments and Checkpoint-Driven Expense Tracking" amendment and the
reference for how the code is organised. What the app must do, and what users need to know to
use it, is specified in [REQUIREMENTS.md](REQUIREMENTS.md); the decisions behind the
user-facing behaviour are recorded in section 13 and the runtime facts that affect usage in
section 14.

## 1. Starting point and assumptions

The repository was an empty `flutter create` scaffold when this work started. The amendment
refers to an existing investment domain, BLoCs, parsers and a Firestore architecture; none of
them existed, so the following decisions were taken:

| Topic | Decision |
| --- | --- |
| Investments | One investment domain (`features/investments`) is built and extended by goals. There is no second investment subsystem. |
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
    accounts/           bank accounts, credit cards, statements, bank catalogue (assets/banks)
    events/             event index, accounting rules, aggregates, event processor
    ingestion/          sources, checkpoints, parsing, classification, categorization, review queue
    goals/              goals, budget items, contributions, allocations, savings, projections
    investments/        holdings, valuations, dividends, performance
    insights/           deterministic insight engine, salary history
    home/, profile/     summary screen, income and settings
    */presentation      screens and cubits
  shared/widgets/       store-backed cubit, form sheet, cards, rings, bar chart
  app/                  composition root, theme, navigation shell, sample data
```

Domain and application code is plain Dart and is tested without widgets. Each screen has a
cubit that loads a read model from the services and reloads whenever a store transaction
commits; screens never write to the store directly.

## 3. Strictly separated concepts

| Concept | Stored as | Purpose |
| --- | --- | --- |
| Financial event | `financialEventIndex` (compact), plus the derived lookups `eventAmountIndex` and `eventSourceReferences` that hold fingerprints only | Dedupe, reconciliation, correction and reversal. Never a user-facing history. |
| Financial aggregate | `financialAggregates` | Daily and monthly metrics. The only input for analytics. |
| Goal | `goals`, `goalBudgetItems`, `goalContributions`, `goalAllocations` | Targets, funding and budgets. |
| Savings allocation | `savingsAllocations` | Indefinite savings without target or deadline. |
| Investment | `investments`, `investmentValuations`, `investmentDividends` | Holdings, valuation history and dividend dates. |
| Source checkpoint | `sourceCheckpoints` | Per source and account incremental sync state. |

There is no transaction ledger. Raw message bodies are processed in memory and discarded.

## 4. Accounting model

Every event becomes a `FinancialEventIndexEntry`. `AccountingRules.effectsOf(entry)` is a pure
function that returns linear deltas: aggregate metrics, account balances, card liabilities, goal
counters and statement payments. Because the effects are a function of the compact entry alone,
a correction is `reverse(old entry)` followed by `apply(new entry)` inside one store transaction.

Idempotency: the entry (keyed by its fingerprint) and its effects are written in the same atomic
transaction, and an entry whose status is `applied` is never applied again.

Reconciliation check: `AggregateAuditor` recomputes every daily and monthly aggregate from the
applied index entries with the same rules and reports any stored total that differs. It is
available under Income and settings and runs in the test suite after reviews, corrections,
dismissals and re-imports.

| Event | Spending | Income | Other effect |
| --- | --- | --- | --- |
| Bank debit, card purchase, card fee, card interest | yes | | account balance or card liability |
| Card refund, bank refund | offsets spending | no | reduces liability or raises balance |
| Card bill payment | no | | bank balance down, card liability down (once per reconciliation group) |
| Internal transfer, cash withdrawal | no | no | moves balance between own accounts or to the cash wallet |
| Investment contribution or withdrawal | no | no | asset movement |
| Dividend paid to bank | no | yes (investment income) | bank balance up |
| Dividend reinvested | no | no | holding grows, no cash |
| Goal or savings contribution | no | no | goal funding up |
| Expense attributed to a goal | yes (once) | | goal spent up, available funding down |
| Salary, other income | | yes | bank balance up |

Aggregates are kept per currency. Nothing is converted between currencies.

## 5. Goals

* Cash net = cash contributions - cash withdrawals.
* Available cash funding = max(0, cash net - goal spending).
* Funding value = max(cash net, goal spending) + market value of linked investments. Spending
  that was already paid for the goal keeps counting as progress, otherwise a goal paid for in
  instalments could never complete.
* Remaining target = target - funding value. Progress = funding value / target.
* Remaining budget = target - goal spending.
* An investment holding is linked by percentage or by units. The fractions of one holding
  across all goals and savings allocations can never exceed 100 %.
* Projections use `FV = P(1+r)^n + C[((1+r)^n - 1)/r]` with `r = 0` handled separately. A
  return is only assumed when the user configured an annual assumption for the goal, and
  projections are always labelled as such.
* Status is derived: planning, active, on track, at risk (projected shortfall up to 15 % of
  target), behind schedule (larger shortfall or deadline passed), completed, paused, cancelled.

## 6. Checkpoint-driven ingestion

```
load checkpoint -> fetch new content -> filter OTP / non-financial -> parse -> normalise
-> dedupe -> classify + reconcile -> persist index entry + effects (one transaction per event)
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
  sources by amount, instrument, direction and a short time window.
* An invalid or expired cursor triggers a bounded resync window; dedupe absorbs the overlap.
* Malformed financial messages leave a minimal failure marker (no body) that can be retried or
  marked unsupported.
* OTP and authentication messages are dropped before parsing and nothing about them is stored.

### Android notification listener limitations

A notification listener only sees notifications posted while it is connected. Notifications
that arrive while the listener is disabled, the app is force-stopped, or the device restricts
background work are lost, and Android offers no historical replay. Sparemint therefore treats
this source as best effort: event ids are deduplicated, the checkpoint records the last
processed event, and statement import or another source is needed to backfill gaps.

## 7. Data that is never stored

Raw emails, SMS bodies, notification payloads, OTP values and full transaction descriptions.
The review queue keeps only amount, merchant, date, payment source, suggestion and confidence,
and an item is deleted as soon as it is reviewed. An optional recent-activity cache (30 items)
exists for convenience and is never read by calculations.

## 8. Investments

* A holding tracks units, cost basis (average cost), market value, lifetime contributions and
  withdrawals, realised gains and dividends. Every change of value also writes a valuation.
* Total return = unrealised gain + realised gain + cash dividends. Reinvested dividends enlarge
  the holding without adding contributed capital, so they are part of the return exactly once.
* A percentage allocation is a constant share of the holding and takes its share of every
  contribution and redemption. A unit allocation is a fixed number of units; units owned by a
  goal can only be sold by naming that allocation.
* A dividend reported by the bank and recorded on the holding is linked to one event, whichever
  arrives first.

## 9. Insights

Every insight is a pure function in `InsightRules` and carries its formula and evidence.
Month and quarter comparisons use complete periods only.

| Insight | Rule |
| --- | --- |
| Spending change | last complete month vs the month before, at least 5 % |
| Savings rate | (income - spending) / income, last complete quarter vs the one before |
| Category trend | category total strictly higher in each of three months, at least 10 % overall |
| Salary change | latest revision vs the previous one |
| Spending vs salary | average monthly spending after vs before the revision, compared with the salary change |
| Goal at risk | projected shortfall on the target date |
| Investment return | value at month end - value at month start - contributions + withdrawals + cash dividends |
| Recurring expense | merchant total within 10 % of its three-month average in every month |

## 10. Navigation

Five primary destinations: Home, Review, Goals, Insights, Accounts. Accounts consolidates bank
accounts, credit cards and investments. Bank accounts and cards are drawn as cards
(`FinancialInstrumentPreview`) in a wallet; `InstrumentSetupCubit` drives their step-by-step
setup and editing. A full account or card number exists only inside
`SensitiveIdentifierInput`, which validates it (`BankAccountNumber`, `CardNumber`) and hands
on an `InstrumentIdentifier` holding the last four digits and a masked form. Salary history, sources, rules and the data-handling
principles are opened from the app bar. Review is an inbox: reviewed items leave it, and the
"recently processed" list below it is the capped convenience cache from section 7.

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
  Unknown formats become failure markers rather than guesses; new formats are added as rules
  and `FinancialMessageParser.version` is bumped.
* **Thresholds.** The at-risk share (15 %), matching windows (15 minutes across sources, 36
  hours for day-only sources, 2 days for transfers, 5 days for card payments, 3 days for
  dividends) and insight thresholds are constants that may need tuning with real data.
* **Reversing investment events.** Corrections reverse aggregates, balances, card liabilities
  and goal counters. Holding state (units, cost basis) is not reversed automatically.
* **Migration.** No earlier data model existed, so there is nothing to migrate. Checkpoints
  and failure markers record the parser version that produced them, which is the hook for
  reprocessing when parsing rules change.
* **Data management.** There is no export, backup, restore or reset in the app (see
  REQUIREMENTS §6).
* **Manual entries.** "Add manually" records INR only; other currencies arrive only through
  imports.
* **Currencies.** Accounts, cards, goals, pots and holdings can be created in INR, USD, EUR or
  GBP. The parser also reads AED and SGD amounts, which then have no matching account.

## 13. Decision records

Each record states the decision, why it was taken and what it means for someone using the
app. The product-level summary is REQUIREMENTS §3.

| ID | Decision | Rationale | Consequence for usage |
| --- | --- | --- | --- |
| D-01 | No transaction ledger: events are kept as compact `FinancialEventIndexEntry` fingerprints and daily and monthly `FinancialAggregate`s (§3). | Privacy and bounded storage; every analytic needs only totals. | No list of past transactions. Charts, categories and insights are the history; only the last 30 items can be corrected. |
| D-02 | Raw message text is processed in memory and discarded; failures keep a marker without text (§6, §7). | Messages contain personal data and OTPs. | A failed message can be retried only while the pasted text is still in memory (50 most recent pasted messages, until the app closes). |
| D-03 | Classification, categorisation and insights are explicit rules (`FinancialMessageParser`, `Categorizer`, `EventClassifier`, `InsightRules`). | Explainable, testable, offline, no service. | Every result shows its rule. Unknown formats and payees are never guessed. |
| D-04 | An event is applied automatically only when every rule was certain; otherwise it gets a `ReviewReason` and waits in Review without touching totals. | A silent wrong guess is worse than a question. | Investment debits, unknown payees, unclear transfers, possible card payments and events on unlinked instruments always need one decision. Confidence is shown but does not gate application. |
| D-05 | `AccountingRules.effectsOf` is the single source of truth for what counts as spending and income (§4). | Avoid double counting across cards, transfers and investments. | Card bills, own transfers, cash withdrawals, investments and goal contributions never count as spending; refunds offset spending. |
| D-06 | Instruments are matched by last 4 digits from the message, never inferred from the bank name. | The instrument is a fact of the source. | Accounts and cards must exist with correct last 4 digits before importing; two instruments with the same digits are ambiguous. |
| D-07 | User decisions can become user rules that outrank built-in rules. | Review work shrinks over time. | Rules are listed and deletable in Income and settings; deleting a rule does not reprocess past events. |
| D-08 | Cloud Firestore (project `sparemint-57320`) with Firebase Auth (e-mail and password, Google); each user's data lives under `users/{uid}` and security rules allow only that user, once their e-mail is verified (§14). | Durable storage with offline support on Android, Windows and web, and the same data on every device the user signs in on. Verification proves the user owns the address before it holds data or receives a merged Google sign-in. | Google sign-in is unavailable on Windows. A new password account opens only after its e-mail link is followed. Losing access to every sign-in method loses access to the data. |
| D-09 | Money is integer minor units per currency; aggregates are per currency; no conversion. | Exact arithmetic, no rate service. | Totals in different currencies are shown separately. Currency of an account, card, goal or holding is fixed at creation. |
| D-10 | The reporting calendar uses the device's UTC offset captured at start-up (`AppServices.localOffset`). | One consistent calendar for aggregates and message times. | After a time-zone or daylight-saving change, restart the app. Events already recorded keep their day. |
| D-11 | Comparisons use complete periods only. | A running month compared with a full one gives false alarms. | Month-over-month insights appear only after a month ends. |
| D-12 | Projections assume a return only when the user set one per goal. | No hidden optimism. | Without an assumption, projections are contributions only. |
| D-13 | Salary history is append-only. | A permanent record makes revision comparisons trustworthy. | Mistakes are corrected by adding a new revision. |
| D-14 | Corrections are `reverse(old)` + `apply(new)` of the compact entry in one transaction; investment holding state is not reverted. | Exact without a ledger. | Category changes and "cash was spent" are offered for recent items; investment mistakes are fixed on the holding itself. |
| D-15 | Every source has a checkpoint advanced only after all outcomes are durable; every message and statement row has a fingerprint. | Imports must be idempotent and resumable. | Re-pasting or re-importing is always safe; ignored items stay ignored. |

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

* Instants are stored in UTC. Day, month, quarter and year keys (`yyyy-MM-dd`, `yyyy-MM`,
  `yyyy-Qn`, `yyyy`) are computed with the reporting offset captured at start-up.
* Message dates are read day-first. A date without a time is noon local time, or the receipt
  time when it is the same day. Dates more than one day ahead of, or more than 400 days
  before, the receipt time are replaced by the receipt time. Statement rows are not subject
  to this limit.

### Limits and constants that users notice

| Constant | Value | Where |
| --- | --- | --- |
| Recently processed list | 30 items | `RecentActivity.capacity` |
| Pasted messages kept in memory for Retry | 50 | `PushMessageSource._retryCacheSize` |
| Statement files remembered per account | 24 fingerprints (rows are deduplicated regardless) | `StatementImportSource._rememberedFiles` |
| Resync window after an invalid cursor | 30 days | `MessageSource.resyncWindow` |
| Cross-source / date-only / transfer / card payment / dividend windows | 15 min / 36 h / 2 d / 5 d / 3 d | `IngestionPipeline`, `EventClassifier`, `FinancialEventProcessor` |
| Card payment counts towards a statement | statement date - 1 day to due date + 10 days | `EventClassifier.statementGrace` |
| Goal at-risk share | 15 % of target | `GoalStatusEvaluator.atRiskShortfallShare` |
| Chart ranges | 14 days, 6 months, 5 years | `InsightsService` |
| Navigation rail | width >= 840 px | `app.dart` |
| Default currency | INR | `Money.defaultCurrency` |

### Reload behaviour

Screens are `StoreCubit`s that reload after a store commit. Commits arriving in a burst, such
as a statement import, are coalesced into one reload per screen.
