# Sparemint

A personal finance companion built with Flutter. It tracks spending and income, goals and
general savings, investments and their returns, salary history, and reconciles credit cards
and bank accounts, without keeping a transaction ledger.

All categorisation, classification and insights are deterministic rules and arithmetic.
There is no AI, machine learning or cloud service involved.

## What it does

- **Review inbox.** Bank, card and UPI alerts are parsed, deduplicated and classified. Clear
  cases are applied by rule; unknown merchants, unclear transfers and possible card payments
  wait for a one-tap decision. Reviewed items leave the inbox.
- **Correct accounting.** Card purchases are spending once; paying the card bill only settles
  the liability. Own-account transfers, cash withdrawals, investment movements and savings
  contributions are never spending. Refunds offset spending. Cash dividends are income once.
- **Goals and savings.** Target, optional deadline, contribution plan, budget breakdown,
  progress, projections and a derived status. Savings pots accumulate without a target.
- **Investments.** Holdings with valuation history, realised and unrealised gains and
  dividends. A holding, or part of it, can be linked to exactly one goal.
- **Insights.** Daily, monthly and yearly charts and insight cards that show the calculation
  behind them.
- **Privacy.** Message text, OTPs and full descriptions are never stored. Only daily and
  monthly totals and a compact index for dedupe and corrections are kept, on the device.

## Run

```
flutter pub get
flutter run -d windows        # or: -d chrome, or an Android device
```

An empty app offers **Try with sample data**, which feeds four months of activity through the
real ingestion pipeline. To import your own data, add your accounts under **Accounts** (with
the last 4 digits shown in your alerts), then use **Review → Paste messages** (one alert per
paragraph) or **Import statement** (pasted CSV). Data is stored only on the device; see
[docs/REQUIREMENTS.md §6](docs/REQUIREMENTS.md#6-important-technical-facts-for-users).

## Test

```
flutter analyze
flutter test
```

The financial logic is tested without widgets: accounting rules, goals and projections,
checkpoint behaviour (resume, restart, partial failure, overlap, duplicates, invalid cursors,
multiple sources), reconciliation, investments and insights.

## Documentation

* [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md): what the app must do, the product decisions
  that shape how it is used, and technical facts users need (where data lives, CSV format,
  date handling, limits).
* [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): the accounting model, the checkpoint
  pipeline, what is and is not stored, decision records, runtime and storage details, and the
  open decisions (cloud sync and live source connectors are not part of this version).
* [CONTRIBUTING.md](CONTRIBUTING.md): branch naming and the squash-only, linear `main`.
