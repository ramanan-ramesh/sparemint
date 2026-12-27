# Sparemint requirements

This document states what Sparemint must do, the product decisions that shape how it is
used, and the technical facts a user has to know to use it correctly. How the requirements are
implemented is described in [ARCHITECTURE.md](ARCHITECTURE.md); each product decision below
references its technical record there (`D-nn`).

Requirement keywords: **must** is mandatory, **should** is expected unless there is a stated
reason, **does not** marks a deliberate exclusion.

## 1. Purpose and scope

Sparemint tracks what one person spends, by category. It answers three questions:

1. Where did my money go (spending by day, month, year, category and merchant)?
2. How does my spending develop, on its own and next to my salary?
3. How are my investments doing?

It does this from bank, card and UPI alerts and statements, **without keeping a transaction
ledger** and **without any AI or machine learning**. Data is kept in Cloud Firestore and the
app works offline.

**Only spending that has a category is counted.** Sparemint is not a set of books that has to
balance: it does not track what an account holds, what a card owes or what was earned, and
nothing has to be accounted for. A transaction the user does not categorise is simply not
counted.

### 1.1 In scope for version 1.0

* Pasting alert messages and pasting CSV statements; reading the SMS inbox on Android; adding
  expenses manually.
* Bank accounts and credit cards as the instruments alerts are matched to.
* An inbox of transactions that have no category yet, each of which can be categorised or
  skipped.
* Investment holdings.
* Spending analytics in Insights: overall spending, single categories over time and tags
  such as a trip, with shared filters, adjustable charts and saved views.
* Salary history and rule-based insight cards.
* Sample data to explore the app.

### 1.2 Out of scope for version 1.0

| Not provided | Consequence for the user |
| --- | --- |
| Account balances, card dues, credit limits, statements and billing cycles | Never asked for, stored or shown. |
| Income, transfers between own accounts, card bill payments | Recognised so that they are not mistaken for spending, then dropped. Nothing is recorded about them. |
| Goals, savings pots and budgets | Not available. |
| Automatic reading of e-mail (Gmail, IMAP) or Android notifications | Alerts are pasted or read from SMS. The engine is ready for these sources (see ARCHITECTURE §12). |
| File picker for statements | The CSV text is pasted into a text field. |
| Export, backup, restore, delete-all | Not available in the app; see §6. |
| Currency conversion | Totals are shown per currency and never combined. |
| A ledger of all past transactions | There is no ledger screen and no message text. Insights lists the counted expenses behind a category, a tag or an interval of a chart with date, payee, category, tags, account and amount. |
| Bill reminders, notifications | Not available. |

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
  pixels of width, a navigation rail from 840 pixels. Insights arranges its panels in one,
  two or three columns and uses the full width of a wide window.
* **R-PLAT-4** The app must keep working offline after its first start. Changes made offline
  are uploaded when a connection is back. The first start needs a connection to sign in.

## 3. Product decisions that affect usage

Each decision is binding for version 1.0. The "Why" column is the short form; the technical
record is in ARCHITECTURE §13.

| # | Decision | What the user experiences | Why | Record |
| --- | --- | --- | --- | --- |
| P-1 | No transaction ledger | There is no ledger and no stored message. Past activity is visible as totals, charts and category breakdowns, and Insights lists the counted expenses behind a figure with their date, payee, category, tags, account and amount. | Privacy and storage size; analytics need only totals and compact entries. | D-01 |
| P-2 | Message text is never stored | After an import only amount, date, merchant, instrument and category remain. A message that could not be read leaves nothing behind. | Privacy. | D-02 |
| P-3 | Deterministic rules only, no AI | Every category and insight comes from a rule. Unknown merchants are not guessed; they wait in Review. | Explainability and predictability. | D-03 |
| P-4 | Only categorised spending counts | Spending is counted by itself only when its category, its account or card and the message are all certain. Everything else waits in Review and is not counted until the user gives it a category. Skipping an item, or leaving it there, is fine: nothing has to be dealt with. | The app tracks expenses by category; it is not a ledger that must balance. | D-04 |
| P-5 | Card purchases are spending once | A purchase counts when it is made. Paying the card bill is not spending and is not recorded. | Avoid double counting. | D-05 |
| P-6 | Withdrawn cash is counted only on request | An ATM withdrawal waits in Review with "Cash spending" suggested. The user counts it with one tap or skips it. | Whether cash was spent is not in the message. | D-05 |
| P-7 | What is not spending is not recorded | Transfers between own accounts, card bill payments, investment debits, salary and any other money received, and statement notices are read, recognised and dropped. | They are not expenses, and nothing else is tracked. | D-05 |
| P-8 | Accounts and cards have no balances | An account or card is a bank or issuer, the last four digits, a type and a currency. No balance, amount owed, limit or billing cycle is asked for or shown. Alerts are matched by the **last four digits**; spending on an instrument that was not added waits in Review. | An instrument only says where money was spent. | D-06, D-16 |
| P-9 | Remembered decisions | Categorising a payee with "Remember" on creates a rule that categorises the same payee automatically in future. "Always skip" creates a rule that drops the payee from now on. Rules are listed and can be deleted in Income and settings. Deleting a rule does not change past totals. | Less work over time. | D-07 |
| P-10 | Private cloud storage | Data is stored in Cloud Firestore under the signed-in user's account, readable only by that user, with a copy on the device for offline use. Losing access to every sign-in method of the account loses access to the data. | Durable storage on all platforms, the same on every device. | D-08 |
| P-11 | One currency per account, no conversion | An account, card or holding has a fixed currency chosen at creation. Totals are kept per currency. Manual entries are in INR. | Conversion needs rates and a service. | D-09 |
| P-12 | Dates follow the device's UTC offset at start-up | Days, months and message times use the offset the device had when the app started. After travelling or a daylight-saving change, restart the app. | Single, predictable reporting calendar. | D-10 |
| P-13 | Complete periods only for comparisons | Month comparisons start once a period is over; the running month is never compared with a full one. | Avoid misleading early alarms. | D-11 |
| P-15 | Salary history is append-only | A revision cannot be edited or deleted; a correction is a new revision. | Permanent record for comparisons. | D-13 |
| P-16 | Corrections to counted items | The category of a recent item can be changed or split, a refund can be linked to its purchases, and an item can be taken out of the totals again. The same form opens from any expense listed in Insights, where its category and tags can be changed or the expense taken out. Investment holdings (units, cost) are never reverted automatically. | Corrections must be exact without a ledger. | D-14 |
| P-17 | Skipped items stay skipped | "Skip" in Review leaves totals unchanged and the same message is not imported again. | Idempotent imports. | D-15 |
| P-18 | Tagged spending is analysed on its own | An expense with a tag, such as a trip, is left out of Overview, Categories and the trend insights and shows under its tag in Insights, with its own total, categories and timeline. The scope "All spending" or "Tagged spending" includes it on request; the scope in use is always shown. Home shows everything that was spent. | A trip must not distort everyday trends. | D-18 |

## 4. Functional requirements

### 4.1 First start and sample data

* **R-START-1** An empty app must show "Welcome to Sparemint" on Home with **Add an account**
  and **Try with sample data**.
* **R-START-2** Sample data must be loaded only when no bank account exists, and must pass
  through the real ingestion pipeline (four months of accounts, a card, salary history,
  investments and activity, including messages that are not spending). The option is also
  offered under Income and settings while the app is empty.
* **R-START-3** There is no "remove sample data" action. Sample data is meant for exploring;
  to start over, clear the app's data (§6).

### 4.2 Navigation

* **R-NAV-1** Four primary destinations: **Home, Review, Insights, Accounts**. Review shows a
  badge with the number of transactions that wait for a category. Insights has three sections
  of its own, **Overview, Categories and Tags**, switched inside the destination.
* **R-NAV-2** **Income and settings** is opened from the app bar and holds the account (sign-in
  methods, sign out), salary history,
  sources, categorisation rules, the data-handling principles and the consistency check.

### 4.3 Accounts and cards

* **R-ACC-1** A bank account has: bank, account number (last 4 digits), type (Savings,
  Current, Salary or **Cash**) and currency (chosen at creation only). Its name is derived
  from the bank and the type. Cash on hand has neither a bank nor a number.
* **R-ACC-2** A credit card has: issuer, card name, card number (last 4 digits) and currency
  (at creation only).
* **R-ACC-3** A number is entered either as exactly its last 4 digits or in full. A full card
  number must have a supported length and pass the Luhn checksum; a full account number is
  checked for structure only (digits, and the bank's length where it is known). Neither check
  claims that the number exists or belongs to the user. Only the last 4 digits, the way they
  were entered and a masked form (`XXXX XXXX XXXX 1234`) are kept; the full number never
  leaves the input, is never shown again and CVV, PIN and OTP are never asked for.
* **R-ACC-4** Deleting an account or card must leave past totals and investments unchanged;
  later spending on it waits in Review instead of being categorised by rule. A **deactivated**
  account or card stays in the wallet but is no longer matched to alerts.
* **R-ACC-7** Supported currencies for accounts, cards and holdings: INR, USD, EUR, GBP.

* **R-ACC-10** The bank of an account is chosen from a bundled catalogue of Indian banks, searched by
  name or IFSC code. Each bank shows its logo when one is bundled and its initials otherwise, and is
  stored by its lowercase IFSC prefix (code). The catalogue works offline; its names and symbols
  come from https://github.com/praveenpuglia/indian-banks.

* **R-ACC-11** The app **does not** ask for, store or show what an account holds, what a card
  owes, a credit limit, a statement or a billing cycle, and no transaction changes anything on
  an account or card.
* **R-ACC-12** Accounts and cards are added and edited in a card-first setup: a drawn card that
  follows each input, one question at a time (bank or issuer, number, type for an account,
  review). The currency is chosen on the review step. Wallet and detail screens show the same
  card with the bank logo and code. Editing changes only the details the user changed and
  never asks for the number again unless the user chooses to replace it. Motion is reduced
  when the system asks for it.
### 4.4 Importing activity

* **R-IMP-1 Paste messages.** The user pastes one or more alerts; **messages are separated by
  an empty line**. The text is processed in memory and discarded.
* **R-IMP-2** OTP, verification and login-code messages must be discarded before parsing and
  leave no trace. Reminders, future debits ("will be debited"), declined, failed or cancelled
  transactions, refunds that were only initiated and offers must be treated as non-financial.
* **R-IMP-3** The parser must recognise common Indian bank, card and UPI alert formats:
  debits, credits, card purchases, refunds and reversals, card fees and interest, card payment
  confirmations, ATM withdrawals, salary, dividends, investment debits (SIP, mutual funds,
  common brokers, NPS, PPF) and card statement notices. It recognises what is not spending in
  order to keep it out (P-7). Amounts may be written with `Rs`,
  `INR`, `₹`, a currency symbol (`$`, `€`, `£`, `¥`) or an ISO code such as `USD`, `EUR`,
  `GBP`, `CHF`, `AED` or `SGD`; an amount without a currency is INR.
* **R-IMP-3a** A message must be classified from the instrument it names, the direction of the
  action on that instrument and the nature of the transaction together, never from a single
  keyword: a refund credited to a card is a refund and not a bill payment, a payment received
  on a card is a bill payment and not a purchase, a bank debit towards a credit card
  is a bill payment and not spending, and a credit of the other party ("... debited; RAMESH
  credited") does not make a debit a credit.
* **R-IMP-3b** The transaction amount is the one worded with the action. Available balances,
  available limits, total and minimum dues and rewards must never be taken as the amount.
* **R-IMP-3c** An amount in another currency than the account or card must not be converted
  and must not be taken as an amount in the account's currency. The item waits in Review until
  the user enters the amount that was actually debited or credited.
* **R-IMP-3d** A card that the message does not call a credit card is treated as one only when
  a registered credit card matches it or the message itself shows it (available limit, dues, a
  payment credited to it). Otherwise the spending waits in Review.
* **R-IMP-4** Dates in messages are read day-first (`dd-MM-yy`, `dd/MM/yyyy`, `dd-MMM-yy`,
  `dd/MMM/yyyy`, `ddMMMyy`, `dd MMM yyyy`) or ISO (`yyyy-MM-dd`). Value dates and due dates
  are not the transaction date. A date without a year (`On 29-11`) takes the year from the
  arrival time when exactly one year puts it within the last 180 days, and the item says so.
  A message without a date is dated at the
  moment it is pasted; a date without a time is placed at noon (or at the paste time when it
  is today). A date more than 400 days before the paste or more than one day after it is
  treated as implausible and replaced by the paste time, so **alerts older than about 13
  months must be imported from a statement instead**.
* **R-IMP-5** A financial-looking message that cannot be read is counted in the import summary
  and otherwise leaves nothing behind: no marker, no item in Review. To try again, the message
  is pasted or imported again.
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
  * rows without a valid date or amount are reported as unreadable.
* **R-IMP-7** Importing the same file again must import nothing. Overlapping statements must
  not double count: every row has its own fingerprint.
* **R-IMP-8** The same expense reported by several sources (an SMS and a statement row) must
  be counted once. Matching windows: 15 minutes across sources with times, 36 hours when a
  source gives only a date. A shared bank or network reference matches regardless of time.
* **R-IMP-9 Add expense** records cash spending or anything no message reported: amount in
  INR, with optional payee, category, account or card and date.
* **R-IMP-10** Each import must end with a one-line summary: categorised, to categorise, not
  spending, already known (duplicates), not financial (including OTPs) and could not be read;
  or "Nothing new to import".
* **R-IMP-11** On Android the app can read the SMS inbox after the user grants permission. The user
  chooses how much history to import the first time; afterwards new messages are imported when
  the app starts, returns to the foreground or receives an SMS. Messages go through the same
  pipeline as pasted ones (R-IMP-2 to R-IMP-8); nothing is read without permission, and message
  bodies are discarded after parsing.

* **R-IMP-12 Re-check.** Items waiting in Review are classified again with the current
  accounts, cards, rules and parser when the SMS inbox is read at start-up, after an SMS
  import, when an account, card or rule is added or changed, and on **Re-check** in Review.
  Their messages are read again from the sources
  that still hold them (the SMS inbox, or pasted text still in memory); nothing that was not
  imported before is imported. An item that is now certain is counted, one that turns out not
  to be spending is dropped, and both leave the queue; the others are refreshed in place.
  Items whose message can no longer be read stay as they are.

### 4.5 Review inbox

* **R-REV-1** Review lists the transactions that have no category yet, newest first. It is
  optional: an item left there is not counted and blocks nothing.
* **R-REV-2** Each item shows amount, payee, date and the paying account or card, and a note
  only when there is something the user should know (a foreign amount, a card of unknown kind,
  withdrawn cash, wording that leaves the event unclear).
* **R-REV-3** An item is spending (a purchase, fee or interest) when money went out and a
  refund when it came back. **Choosing a category counts it**. When the source leaves the
  interpretation open, **Classify** must first resolve whether it was a bank-account or
  credit-card event, or confirm that it was not spending. A known category is offered as a
  one-tap answer only after the interpretation is settled.
* **R-REV-4** **Edit** corrects the amount, the date and the payee, splits the amount across
  categories and switches **Remember for <payee>** (on by default). If the source could not
  identify the paying instrument, **Classify** can select a registered account or card in the
  amount's currency, or leave it as not tracked.
* **R-REV-4a** For an amount in a foreign currency the form asks for the **amount actually
  debited** (or credited) in the currency of the account or card and cannot be saved without
  it. Amount fields in Review accept decimals and a leading minus: a negative amount records
  the opposite direction, so a negative purchase is a refund and a negative refund is spending.
  Zero is rejected.
* **R-REV-5** **Skip** drops an item without counting it; after skipping, **Always skip**
  remembers the payee so that it is never asked about again. **Skip all** clears the inbox.
  A categorised or skipped item must leave the inbox immediately.
* **R-REV-6** "Recently categorised" shows the last **30** counted items. Their category can
  be changed (moving the amount between categories) or split, a refund can be linked to the
  purchases it gives back, and **Do not count this** takes an item out of the totals again.
  The list is a convenience only and is never used in calculations.
* **R-REV-7** A category is chosen with a searchable drop-down, not a horizontal list. The user can
  create a category from the search text, and **Split across categories** divides one expense
  between several categories; the parts must add up to the amount and each part counts towards
  its own category.

### 4.6 Investments

* **R-INV-1** A holding has: name, type (mutual fund, stock, fixed deposit, bond, gold,
  retirement fund, other), currency, units held, amount invested so far and current value.
  The opening position is not a contribution.
* **R-INV-2** Buy, sell, record dividend, update value, edit and remove are available on the
  holding. Buying and selling are asset movements, not spending.
* **R-INV-3** A cash dividend is part of the return once; a reinvested dividend adds units and
  is part of the return through the value of the holding.
* **R-INV-4** Update value changes only the unrealised gain.
* **R-INV-5** Total return = unrealised gain + realised gain + cash dividends.

### 4.7 Home and insights

* **R-INS-1** Home must show what was spent in the current month next to the previous month's
  total, the number of transactions waiting for a category, the top categories of the month,
  the last six months and up to two insights.
* **R-INS-2** Insights must show spending analytics in three sections that share one set of
  filters. All figures are arithmetic on the counted expenses; nothing is estimated, advised
  or generated.
* **R-INS-2a Scope.** Figures are made of **untagged spending** unless the user chooses
  **Tagged spending** or **All spending**. The scope in use must always be visible, and
  moving between sections must not change it. Opening a tag in Tags shows that tag only and
  leaves the scope of the other sections as it was. Selecting tags in the filters limits
  every figure to them.
* **R-INS-2b What counts.** Purchases, fees and interest count; a refund reduces spending in
  its category; transfers, card bill payments, income and investments never count. Spending
  without a category must appear as **Unclassified**, never be left out, and a composition
  must say how much of it there is. An expense split over categories counts in each with its
  part and once as a transaction. An expense with several tags shows under each tag and
  counts once in every other total. Amounts in different currencies are never added: every
  figure is in one currency, chosen in the filters when there are several.
* **R-INS-2c Filters.** Date range (this month, last month, last 3, 6 and 12 months, this
  year, previous year, all time, or a custom range), interval (daily, weekly, monthly,
  quarterly, yearly, as far as the range gives 2 to 62 points; chosen automatically
  otherwise), scope, comparison (previous period or same period last year), categories, tags,
  accounts and cards, and currency. Presets move on with time; a custom range stays fixed.
  Active filters must show as chips that remove them, with one action to reset all. Filters
  open in a bottom sheet on phones and tablets and stay open in a side panel on wide windows.
* **R-INS-2d Overview.** Total spent, monthly average, top category and the change against
  the previous period; spending per interval as columns or a line, optionally with the
  comparison period; the category composition as a donut with names, amounts and shares, or
  as ranked bars; the top categories, top merchants and investing. Tapping an interval must
  show its categories and its expenses. Tapping a category must open it in Categories.
* **R-INS-2e Categories.** A searchable list with icon, name and amount, in which the
  selected category is marked. For a category: total, monthly average, highest interval,
  change, number of transactions and transactions per month, average transaction and the
  direction (average change per interval); the trend as a line or columns; this month and
  this year so far against the same days before, and the selected range against the period
  before it; and its expenses, which can be searched by payee, limited to an account or to
  dates, and sorted. Up to five categories can be compared as lines, stacked or grouped
  columns and ranked amounts.
* **R-INS-2f Tags.** Every tag as a card with total, number of transactions, largest category
  and dates, searchable and sortable by total, recency or name; a tag whose spending lies
  outside the range says so. For a tag: total, transactions, average, first and last date;
  its category composition; its spending per interval and cumulatively; and its expenses.
  A category of the composition lists its expenses inside the tag and can be opened in
  Categories, where the scope of the filters applies and is shown.
* **R-INS-2g Chart settings.** Each chart has its own settings, offering only what applies to
  it: chart type, metric (total, average per transaction, number of transactions), interval,
  comparison, sorting and, for a tag, cumulative totals.
* **R-INS-2h Saved views.** The section, filters, selection and chart settings can be saved
  under a name, opened again, renamed, replaced with what is shown and deleted. Names are
  unique.
* **R-INS-2i States.** Insights must tell apart: loading; nothing counted yet; nothing in the
  chosen range; a failed load, with a retry; and figures that could not be refreshed, which
  stay on screen marked as possibly out of date.
* **R-INS-3** Insight cards, each showing its formula and evidence: spending change (at least
  5 % month over month), category trend (rising three months in a row, at least 10 % overall),
  salary change, spending versus salary, monthly investment return and recurring expenses
  (within 10 % of the three-month average every month). Spending change and category trend
  are about untagged spending (P-18).
* **R-INS-4** Salary revisions (effective date, monthly amount, currency, employer, note)
  must show the change against the previous revision.

### 4.8 Settings and checks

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
| NFR-ACC-1 | Money is stored as integer minor units (paise, cents). INR is grouped the Indian way (1,00,000). |
| NFR-PERF-1 | A burst of changes (for example a statement import) must refresh each screen once, not once per row. |
| NFR-PERF-2 | Opening Insights, switching its sections and returning to an earlier filter must not read storage or recalculate what has not changed. |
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
  Two accounts with the same last 4 digits are told apart by their bank only.
* **Paste one message per paragraph.** Without an empty line between alerts, two alerts are
  read as one.
* **Day-first dates.** `03/04/2026` is 3 April 2026.
* **Unreadable messages.** A message that could not be read is not kept in any form; paste it
  again to retry.
* **Manual entries are INR.** Use accounts in other currencies through imports.
* **Time zone.** Restart the app after a change of time zone or daylight-saving time so that
  new events fall on the right day.
* **Data of earlier versions.** Balances, dues, statements, goals and income totals that
  earlier versions stored are no longer read. They are neither shown nor deleted.

## 7. Traceability to tests

| Area | Tests |
| --- | --- |
| Accounting rules, currencies, reporting day, nothing kept on accounts | `test/events/accounting_test.dart` |
| Consistency check | `test/events/aggregate_audit_test.dart` |
| Category picker, search and creation | `test/ingestion/category_picker_test.dart` |
| Parsing, OTP filter, categorisation, rule precedence, skip rules | `test/ingestion/parsing_and_categorization_test.dart` |
| Message classification: instrument, direction, nature, amount, date, confidence | `test/ingestion/message_classification_test.dart` |
| Counting, asking and skipping; what is not spending; corrections; re-check; privacy | `test/ingestion/inbox_test.dart` |
| Checkpoints, resume, restart, partial failure, overlap, duplicates | `test/ingestion/checkpoint_sync_test.dart` |
| Investments and dividends | `test/investments/investment_service_test.dart` |
| Insights, complete periods, salary history | `test/insights/insights_test.dart` |
| Spending analytics: scopes and tags, refunds, what is not spending, duplicates, currencies, corrections, periods and comparisons, saved views | `test/insights/analytics_test.dart` |
| Insights state: filters, selection, chart settings, saved views, reload coalescing, stale figures | `test/insights/insights_cubit_test.dart` |
| Insights screens: sections, drill-down, filters, chart settings, saved views, layouts from phone to desktop | `test/insights/insights_screen_test.dart`, `integration_test/tests/insights.dart` |
| Account and card numbers, amount input | `test/accounts/instrument_identifier_test.dart` |
| Account and card setup and editing without balances or dues | `test/accounts/instrument_setup_cubit_test.dart` |
| Setup screens, masked preview, number privacy, layouts | `test/accounts/instrument_setup_flow_test.dart` |
| Store transactions, Firestore write-through | `test/core/document_store_test.dart`, `integration_test/tests/firestore_round_trip.dart` |
| Registration, e-mail verification, Google merge, security rules | `test/auth/auth_flow_test.dart`, `integration_test/tests/authentication.dart` |
| Money and periods | `test/core/money_period_test.dart` |
| App shell, inbox, forms, sample data, restart, reload coalescing | `test/app/*_test.dart` |
