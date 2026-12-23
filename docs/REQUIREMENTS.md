# Sparemint requirements

This document states what Sparemint must do, the product decisions that shape how it is
used, and the technical facts a user has to know to use it correctly. How the requirements are
implemented is described in [ARCHITECTURE.md](ARCHITECTURE.md); each product decision below
references its technical record there (`D-nn`).

Requirement keywords: **must** is mandatory, **should** is expected unless there is a stated
reason, **does not** marks a deliberate exclusion.

## 1. Purpose and scope

Sparemint is a personal finance companion for one person on one device. It answers four
questions:

1. Where did my money go (spending by day, month, year and category)?
2. How much did I earn and keep (income, savings rate, salary development)?
3. Am I on course for my goals and how are my savings and investments doing?
4. Do my bank accounts and credit cards reconcile (balances, card dues, payments)?

It does this from bank, card and UPI alerts and statements, **without keeping a transaction
ledger** and **without any AI or machine learning**. Data is kept in Cloud Firestore and the
app works offline.

### 1.1 In scope for version 1.0

* Pasting alert messages and pasting CSV statements; adding events manually.
* Bank accounts, a cash wallet, credit cards with statements and bill payments.
* A review inbox for everything the rules cannot decide with certainty.
* Goals, general savings pots, investment holdings and their links to goals.
* Salary history, charts and rule-based insight cards.
* Sample data to explore the app.

### 1.2 Out of scope for version 1.0

| Not provided | Consequence for the user |
| --- | --- |
| Automatic reading of e-mail (Gmail, IMAP) or Android notifications | Alerts must be pasted. The engine is ready for these sources (see ARCHITECTURE §12). |
| File picker for statements | The CSV text is pasted into a text field. |
| Export, backup, restore, delete-all | Not available in the app; see §6. |
| Currency conversion | Totals are shown per currency and never combined. |
| A list of all past transactions | Only the 30 most recent items and aggregated totals are visible. |
| Budgets per category, bill reminders, notifications | Not available. |

## 2. Users and platforms

* **R-PLAT-1** Every user has an account. The app shows a sign-in screen with Sign in and
  Register tabs (e-mail and password), plus Google where the platform supports it (Android
  and web; not Windows), before anything else. New passwords need at least 8 characters with
  an uppercase letter, a lowercase letter and a number. A password account must verify its
  e-mail address through the emailed link before any data opens; until then the app shows a
  verification screen that can re-check, resend the link or switch account. Google accounts
  arrive verified. Forgotten passwords are reset by e-mail.
  All data belongs to the signed-in user and is the same on every device they sign in on.
  Firebase keeps one account per e-mail: signing in with Google to a verified password
  account merges Google into it; when Firebase cannot merge on its own, the app asks for that
  account's password once and then links Google to it. A signed-in user can add the other
  method, and sign out, from Income and settings. Anonymous users from earlier versions keep
  working and are asked to add a method.* **R-PLAT-2** The app must run on Android, Windows and in a web browser from one code base.
* **R-PLAT-3** The layout must adapt to the window: a bottom navigation bar below 840 logical
  pixels of width, a navigation rail from 840 pixels.
* **R-PLAT-4** The app must keep working offline after its first start. Changes made offline
  are uploaded when a connection is back. The first start needs a connection to sign in.

## 3. Product decisions that affect usage

Each decision is binding for version 1.0. The "Why" column is the short form; the technical
record is in ARCHITECTURE §13.

| # | Decision | What the user experiences | Why | Record |
| --- | --- | --- | --- | --- |
| P-1 | No transaction ledger | There is no scrollable history of every payment. Older activity is visible only as totals, charts and category breakdowns. | Privacy and storage size; analytics need only totals. | D-01 |
| P-2 | Message text is never stored | After an import only amount, date, merchant, instrument and the decision remain. A failed message cannot be inspected later and must be pasted again to retry after a restart. | Privacy. | D-02 |
| P-3 | Deterministic rules only, no AI | Every category, classification and insight states the rule that produced it. Unknown merchants are not guessed; they go to Review. | Explainability and predictability. | D-03 |
| P-4 | Uncertain cases wait for the user | Unknown merchants, transfer-or-spending, possible card bill payments, investment debits and events on unlinked accounts appear in Review and do not affect totals until decided. | A wrong silent guess corrupts totals. | D-04 |
| P-5 | Card purchases are spending once | Paying the card bill never counts as spending again; it only reduces what is owed on the card. | Avoid double counting. | D-05 |
| P-6 | Cash withdrawals are not spending | ATM withdrawals move money into the Cash wallet. The user can count a recent withdrawal as spent with one tap ("Was this cash spent?"). | Most cash is spent later and in parts. | D-05 |
| P-7 | Transfers between own accounts, investments and goal contributions are not spending | They move money; income, spending and savings rate are unaffected. | Correct savings rate. | D-05 |
| P-8 | Accounts must be set up before importing | Alerts are matched to accounts and cards by their **last four digits**. Without a match the event goes to Review marked "not linked". | Instrument is a fact from the source, never guessed. | D-06 |
| P-9 | Remembered decisions | Categorising a payee with "Remember" on creates a rule that decides the same payee automatically in future. Rules are listed and can be deleted in Income and settings. Deleting a rule does not change past totals. | Less review work over time. | D-07 |
| P-10 | Private cloud storage | Data is stored in Cloud Firestore under the signed-in user's account, readable only by that user, with a copy on the device for offline use. Losing access to every sign-in method of the account loses access to the data. | Durable storage on all platforms, the same on every device. | D-08 |
| P-11 | One currency per account, no conversion | An account, card, goal or holding has a fixed currency chosen at creation. Totals are kept per currency. Manual entries are in INR. | Conversion needs rates and a service. | D-09 |
| P-12 | Dates follow the device's UTC offset at start-up | Days, months and message times use the offset the device had when the app started. After travelling or a daylight-saving change, restart the app. | Single, predictable reporting calendar. | D-10 |
| P-13 | Complete periods only for comparisons | Month and quarter comparisons start once a period is over; the running month is never compared with a full one. | Avoid misleading early alarms. | D-11 |
| P-14 | Projections are labelled and conservative | A goal projection uses a return only when the user entered one for that goal. | No hidden assumptions. | D-12 |
| P-15 | Salary history is append-only | A revision cannot be edited or deleted; a correction is a new revision. | Permanent record for comparisons. | D-13 |
| P-16 | Limited corrections | A recent item's category can be changed and a recent cash withdrawal can be counted as spending. Other corrections are not offered; investment holdings (units, cost) are never reverted automatically. | Corrections must be exact without a ledger. | D-14 |
| P-17 | Ignored items stay ignored | "Ignore" in Review leaves totals unchanged and the same message is not imported again. | Idempotent imports. | D-15 |

## 4. Functional requirements

### 4.1 First start and sample data

* **R-START-1** An empty app must show "Welcome to Sparemint" on Home with **Add an account**
  and **Try with sample data**.
* **R-START-2** Sample data must be loaded only when no bank account exists, and must pass
  through the real ingestion pipeline (four months of accounts, a card, salary history,
  investments, goals and activity). The option is also offered under Income and settings
  while the app is empty.
* **R-START-3** There is no "remove sample data" action. Sample data is meant for exploring;
  to start over, clear the app's data (§6).

### 4.2 Navigation

* **R-NAV-1** Five primary destinations: **Home, Review, Goals, Insights, Accounts**. Review
  shows a badge with the number of open items.
* **R-NAV-2** **Income and settings** is opened from the app bar and holds the account (sign-in
  methods, sign out), salary history,
  sources, categorisation rules, the data-handling principles and the consistency check.

### 4.3 Accounts and cards

* **R-ACC-1** A bank account has: bank, account number (last 4 digits), type (Savings,
  Current, Salary or **Cash**), currency (chosen at creation only) and current balance. Its
  name is derived from the bank and the type. Cash on hand has neither a bank nor a number.
* **R-ACC-2** A credit card has: issuer (used to recognise bill payments), card name, card
  number (last 4 digits), currency (at creation only), amount currently owed, an optional
  credit limit and a billing cycle (statement day and payment due day of the month, an optional
  next due date; in a shorter month the last day is used). The billing cycle may be set up
  later.
* **R-ACC-3** A number is entered either as exactly its last 4 digits or in full. A full card
  number must have a supported length and pass the Luhn checksum; a full account number is
  checked for structure only (digits, and the bank's length where it is known). Neither check
  claims that the number exists or belongs to the user. Only the last 4 digits, the way they
  were entered and a masked form (`XXXX XXXX XXXX 1234`) are kept; the full number never
  leaves the input, is never shown again and CVV, PIN and OTP are never asked for.
* **R-ACC-4** Deleting an account or card must leave past totals, goals and investments
  unchanged; later alerts for it appear as "not linked". A **deactivated** account or card
  stays in the wallet but is no longer matched to alerts or counted in totals.
* **R-ACC-5** A card statement records statement date, due date, total due and optional
  minimum due. It states only what is due; purchases and payments are tracked separately.
* **R-ACC-6** **Record card payment** must reduce the card's liability and the paying
  account's balance without counting as spending. A payment counts towards a statement from
  one day before the statement date until 10 days after the due date.
* **R-ACC-7** Supported currencies for accounts, cards, goals, pots and holdings: INR, USD,
  EUR, GBP.

* **R-ACC-10** The bank of an account is chosen from a bundled catalogue of Indian banks, searched by
  name or IFSC code. Each bank shows its logo when one is bundled and its initials otherwise, and is
  stored by its lowercase IFSC prefix (code). The catalogue works offline; its names and symbols
  come from https://github.com/praveenpuglia/indian-banks.

* **R-ACC-11** A balance or amount owed is **exact**, **estimated** or **not set**. One that is
  not set is never shown as zero and is left out of totals until the user provides it.
* **R-ACC-12** Accounts and cards are added and edited in a card-first setup: a drawn card that
  follows each input, one question at a time (bank or issuer, number, type or billing cycle,
  amount, review). Wallet and detail screens show the same card with the bank logo and code.
  Editing changes only the details the user changed and never asks for the number again unless
  the user chooses to replace it. Motion is reduced when the system asks for it.
### 4.4 Importing activity

* **R-IMP-1 Paste messages.** The user pastes one or more alerts; **messages are separated by
  an empty line**. The text is processed in memory and discarded.
* **R-IMP-2** OTP, verification and login-code messages must be discarded before parsing and
  leave no trace. Reminders, future debits ("will be debited"), declined or failed
  transactions and offers must be treated as non-financial.
* **R-IMP-3** The parser must recognise common Indian bank, card and UPI alert formats:
  debits, credits, card purchases, refunds and reversals, card fees and interest, card payment
  confirmations, ATM withdrawals, salary, dividends, investment debits (SIP, mutual funds,
  common brokers, NPS, PPF) and card statement notices. Amounts may be written with `Rs`,
  `INR`, `₹`, `USD`/`$`, `EUR`/`€`, `GBP`/`£`, `AED` or `SGD`; an amount without a currency
  is INR.
* **R-IMP-4** Dates in messages are read day-first (`dd-MM-yy`, `dd/MM/yyyy`, `dd-MMM-yy`,
  `ddMMMyy`, `dd MMM yyyy`) or ISO (`yyyy-MM-dd`). A message without a date is dated at the
  moment it is pasted; a date without a time is placed at noon (or at the paste time when it
  is today). A date more than 400 days before the paste or more than one day after it is
  treated as implausible and replaced by the paste time, so **alerts older than about 13
  months must be imported from a statement instead**.
* **R-IMP-5** A financial-looking message that cannot be parsed must become a failure item in
  Review, without its text, offering **Retry** and **Unsupported format**. Retry works only
  while the app still holds the pasted text in memory (the last 50 pasted messages, until the
  app is closed); otherwise the message must be pasted again.
* **R-IMP-6 Import statement.** The user chooses the account or card and pastes the CSV
  export. Requirements on the CSV:
  * comma-separated, optionally quoted (RFC 4180); lines before the header are skipped;
  * a header row with a **date** column (`Date`, `Txn Date`, `Transaction Date`,
    `Value Date`, `Posting Date`) and either an **amount** column (`Amount`,
    `Transaction Amount`, `Amount (INR)`) or **debit/credit** columns (`Debit`, `Withdrawal`,
    `Withdrawal Amt`, `Dr`, ... / `Credit`, `Deposit`, `Deposit Amt`, `Cr`, ...);
  * optional description (`Description`, `Narration`, `Particulars`, `Details`, `Remarks`),
    type (`Type`, `Dr/Cr`, `Cr/Dr`, `Debit/Credit`) and reference (`Ref No`, `UTR`,
    `Transaction ID`, ...) columns;
  * with a single signed amount column and no type column, **a negative amount is a debit on
    a bank statement and a positive amount is a charge on a card statement**;
  * amounts are in the currency of the chosen account or card; dates use the formats of
    R-IMP-4;
  * rows without a valid date or amount become failure items.
* **R-IMP-7** Importing the same file again must import nothing. Overlapping statements must
  not double count: every row has its own fingerprint.
* **R-IMP-8** The same real-world event reported by several sources (an SMS and a statement
  row, a bank debit and the card's payment confirmation, both legs of a transfer, a dividend
  from the bank and from the holding) must be counted once. Matching windows: 15 minutes
  across sources with times, 36 hours when a source gives only a date, 2 days for transfer
    legs, 5 days for card bill payments, 3 days for dividends.
* **R-IMP-9 Add manually** records cash spending or anything no message reported: spending,
  card purchase, income, salary or cash withdrawal, in INR, with optional payee, category,
  account or card and date.
* **R-IMP-10** Each import must end with a one-line summary: applied, to review, statements,
  already known (duplicates), not financial (including OTPs) and could not be read; or
  "Nothing new to import".
* **R-IMP-11** On Android the app can read the SMS inbox after the user grants permission. The user
  chooses how much history to import the first time; afterwards new messages are imported when
  the app starts, returns to the foreground or receives an SMS. Messages go through the same
  pipeline as pasted ones (R-IMP-2 to R-IMP-8); nothing is read without permission, and message
  bodies are discarded after parsing.

### 4.5 Review inbox

* **R-REV-1** Items are ordered: new events, items needing a category, transfer-or-spending
  questions, possible card payments, then failures.
* **R-REV-2** Each item shows amount, payee, date, paying account or card, the reason, a
  confidence and the rule-based explanation.
* **R-REV-3** The choices offered must agree with the facts of the source: money out of a
  bank account can be spending, a card bill payment, an own-account transfer, an investment,
  a goal contribution or a cash withdrawal; money into a bank account can be income, salary,
  a refund, a transfer, an investment withdrawal or a dividend; card-side events can only be
  card purchase, fee, interest, refund or bill payment.
* **R-REV-4** Depending on the choice the user can name the category, the goal or savings
  pot, the card that was paid, the other own account, the investment holding, and whether a
  dividend was reinvested; and can switch **Remember for <payee>** (on by default).
* **R-REV-5** A decided or ignored item must leave the inbox immediately.
* **R-REV-6** "Recently processed" shows the last **30** applied items. Their category can be
  changed (moving the amount between categories) and a cash withdrawal can be counted as
  cash spending. The list is a convenience only and is never used in calculations.
* **R-REV-7** A category is chosen with a searchable drop-down, not a horizontal list. The user can
  create a category from the search text, and **Split across categories** divides one expense
  between several categories; the parts must add up to the amount and each part counts towards
  its own category.

### 4.6 Goals and savings

* **R-GOAL-1** A goal has: name, category, currency (at creation), target budget, optional
  target date, start date, planned contribution and frequency, optional assumed yearly
  return, description and notes.
* **R-GOAL-2** **Set money aside** earmarks money for a goal or pot; it is not spending and
  does not change a bank balance. **Withdraw** is limited to the cash still set aside.
* **R-GOAL-3** Budget items break the target down; **Record a purchase** books spending
  against the goal once, in a category and optional budget item, paid with an account or card.
* **R-GOAL-4** Progress = funding value / target, where funding value = max(cash set aside net
  of withdrawals, goal spending) + market value of linked investments.
* **R-GOAL-5** Status is derived in this order: cancelled, paused or completed by the user;
  completed when funded; planning (start date ahead, or nothing to measure); active (funded,
  no deadline); behind schedule (deadline passed); on track (projection reaches the target);
  at risk (projected shortfall at most 15 % of target); otherwise behind schedule.
* **R-GOAL-6** A goal with funding or spending cannot be deleted; it can be paused, marked as
  completed or cancelled from its detail screen instead.
* **R-GOAL-7** A **savings pot** has no target or deadline, accumulates indefinitely and may
  name the account the money is kept in.
* **R-GOAL-8** An investment holding, or part of it, can be linked to a goal or pot by
  percentage or by units. Across all goals and pots a holding can never be linked more than
  100 %. Setting a link to 0 removes it.

### 4.7 Investments

* **R-INV-1** A holding has: name, type (mutual fund, stock, fixed deposit, bond, gold,
  retirement fund, other), currency, units held, amount invested so far, current value and
  the account dividends are paid into. The opening position is not a contribution.
* **R-INV-2** Buy, sell, record dividend, update value, edit and remove are available on the
  holding. Buying and selling are asset movements, not spending or income. Units owned by a
  goal through a unit link can only be sold by naming that link.
* **R-INV-3** A cash dividend is income once; a reinvested dividend adds units and is part of
  the return, not income.
* **R-INV-4** Update value changes only the unrealised gain; it is never income.
* **R-INV-5** Total return = unrealised gain + realised gain + cash dividends.

### 4.8 Home and insights

* **R-INS-1** Home must show what was spent in the current month next to the previous month's
  total, income, the amount kept and the savings rate, the last six months, the top
  categories of the month and "Where you stand": cash and bank, investments and the amount
  owed on cards.
* **R-INS-2** Insights must offer daily (last 14 days), monthly (last 6 months) and yearly
  (last 5 years) ranges with spending by category ("Where it went"), top merchants and saving
  and investing.
* **R-INS-3** Insight cards, each showing its formula and evidence: spending change (at least
  5 % month over month), savings rate (quarter over quarter), category trend (rising three
  months in a row, at least 10 % overall), salary change, spending versus salary, goal at
  risk, monthly investment return and recurring expenses (within 10 % of the three-month
  average every month).
* **R-INS-4** Salary revisions (effective date, monthly amount, currency, employer, note)
  must show the change against the previous revision.

### 4.9 Settings and checks

* **R-SET-1** Sources must list every import source with its status, last import and how it
  resumes (file fingerprint, time and message id).
* **R-SET-2** **Check totals** must recompute every daily and monthly total from the event
  index and report whether stored totals match, listing up to 10 differences.

## 5. Non-functional requirements

| ID | Requirement |
| --- | --- |
| NFR-PRIV-1 | Message bodies, OTPs, notification payloads and full descriptions must never be written to storage. |
| NFR-PRIV-2 | Data leaves the device only to the user's own Firestore documents (`users/{uid}`), which security rules restrict to that user once their e-mail is verified. |
| NFR-DET-1 | The same input must always produce the same classification, totals and insights. |
| NFR-REL-1 | Every change is one atomic transaction: other screens see either the state before or after it, never a mix. It is written to Firestore as one batch (bulk imports above 500 writes as several). |
| NFR-REL-2 | Importing the same content any number of times must give the same totals. |
| NFR-REL-3 | All state must survive an app restart. |
| NFR-ACC-1 | Money is stored as integer minor units (paise, cents). INR is grouped the Indian way (1,00,000). Derived figures may be shown in whole units. |
| NFR-PERF-1 | A burst of changes (for example a statement import) must refresh each screen once, not once per row. |
| NFR-QUAL-1 | `flutter analyze` reports no issues and `flutter test` passes before a branch lands on `main`. |

## 6. Important technical facts for users

* **Where data lives.** Everything is stored in Cloud Firestore (project `sparemint-57320`,
  region `asia-south1`) under `users/{uid}`, where `uid` is the signed-in Firebase user. Firestore also keeps a copy on the device (IndexedDB on the
  web), so the app works offline and uploads changes later.
* **Starting over.** There is no in-app reset. Clearing the app's data (Android), the
  Firebase data in the app data folder (Windows) or the site data (web) signs the user out;
  the next start creates a new, empty user. The old data stays in Firestore but can no
  longer be reached from the app.
* **Size.** The whole store is loaded into memory at start-up. Because only totals and a
  compact index are kept, years of normal use stay small.
* **Matching depends on last 4 digits.** Enter the last 4 digits exactly as shown in alerts.
  Two accounts with the same last 4 digits cannot be told apart.
* **Paste one message per paragraph.** Without an empty line between alerts, two alerts are
  read as one.
* **Day-first dates.** `03/04/2026` is 3 April 2026.
* **Retry after restart.** Failure markers survive a restart, their text does not; paste the
  message again.
* **Manual entries are INR.** Use accounts in other currencies through imports.
* **Time zone.** Restart the app after a change of time zone or daylight-saving time so that
  new events fall on the right day.

## 7. Traceability to tests

| Area | Tests |
| --- | --- |
| Accounting rules, reconciliation, currencies, reporting day | `test/events/accounting_test.dart` |
| Consistency check, inbox order | `test/events/aggregate_audit_test.dart` |
| Category picker, search and creation | `test/ingestion/category_picker_test.dart` |
| Parsing, OTP filter, categorisation, rule precedence | `test/ingestion/parsing_and_categorization_test.dart` |
| Review decisions, corrections, transfers, card payments, privacy | `test/ingestion/reconciliation_test.dart` |
| Checkpoints, resume, restart, partial failure, overlap, duplicates | `test/ingestion/checkpoint_sync_test.dart` |
| Goal progress, projections, status thresholds | `test/goals/goal_calculations_test.dart` |
| Goal funding, budgets, withdrawals, links, deletion | `test/goals/goal_service_test.dart` |
| Investments, dividends, allocations | `test/investments/investment_service_test.dart` |
| Insights, complete periods, salary history | `test/insights/insights_test.dart` |
| Account and card numbers, billing cycle, amount input | `test/accounts/instrument_identifier_test.dart` |
| Account and card setup, editing, unknown balances | `test/accounts/instrument_setup_cubit_test.dart` |
| Setup screens, masked preview, number privacy, layouts | `test/accounts/instrument_setup_flow_test.dart` |
| Store transactions, Firestore write-through | `test/core/document_store_test.dart`, `integration_test/tests/firestore_round_trip.dart` |
| Registration, e-mail verification, Google merge, security rules | `test/auth/auth_flow_test.dart`, `integration_test/tests/authentication.dart` |
| Money and periods | `test/core/money_period_test.dart` |
| App shell, forms, sample data, restart, reload coalescing | `test/app/*_test.dart` |
