import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/money.dart';
import '../domain/bank_account.dart';
import '../domain/bank_catalogue.dart';
import '../domain/billing_cycle.dart';
import '../domain/credit_card.dart';
import '../domain/instrument_identifier.dart';
import '../domain/institutions.dart';
import 'instrument_setup_cubit.dart';

/// The part of the card an input is currently about.
enum InstrumentField { institution, name, number, type, amount, billing }

/// Everything a card preview shows. It carries the masked number only.
class InstrumentPreviewData extends Equatable {
  const InstrumentPreviewData({
    required this.kind,
    required this.currency,
    this.institution = '',
    this.institutionCode = '',
    this.name = '',
    this.accountKind,
    this.maskedNumber,
    this.amountMinor,
    this.balanceStatus = BalanceStatus.known,
    this.creditLimitMinor,
    this.billing = const BillingCycleDetails(),
    this.isActive = true,
  });

  factory InstrumentPreviewData.ofDraft(InstrumentDraft draft) =>
      InstrumentPreviewData(
        kind: draft.kind,
        currency: draft.currency,
        institution: draft.institution,
        institutionCode: draft.institutionCode,
        name: draft.cardName,
        accountKind: draft.accountKind,
        maskedNumber: draft.identifier?.masked,
        amountMinor: draft.amountMinor,
        balanceStatus: draft.balanceStatus,
        creditLimitMinor: draft.creditLimitMinor,
        billing: draft.billing,
      );

  factory InstrumentPreviewData.ofAccount(BankAccount account) =>
      InstrumentPreviewData(
        kind: InstrumentKind.bankAccount,
        currency: account.currency,
        institution: account.institution.isEmpty
            ? account.name
            : account.institution,
        institutionCode: account.institutionCode,
        accountKind: account.kind,
        maskedNumber: account.identifier?.masked,
        amountMinor: account.hasKnownBalance ? account.balanceMinor : null,
        balanceStatus: account.balanceStatus,
        isActive: account.isActive,
      );

  factory InstrumentPreviewData.ofCard(CreditCard card) =>
      InstrumentPreviewData(
        kind: InstrumentKind.creditCard,
        currency: card.currency,
        institution: card.issuer,
        institutionCode: card.issuerCode,
        name: card.name,
        maskedNumber: card.identifier?.masked,
        amountMinor: card.hasKnownBalance ? card.outstandingMinor : null,
        balanceStatus: card.balanceStatus,
        creditLimitMinor: card.creditLimitMinor,
        billing: card.billingCycle,
        isActive: card.isActive,
      );

  final InstrumentKind kind;
  final String currency;
  final String institution;
  final String institutionCode;

  /// The catalogue bank for this card, if the catalogue is loaded and knows it.
  Bank? get bank {
    final catalogue = BankCatalogue.loaded;
    return catalogue?.byCode(institutionCode) ?? catalogue?.byName(institution);
  }

  final String name;
  final AccountKind? accountKind;
  final String? maskedNumber;
  final int? amountMinor;
  final BalanceStatus balanceStatus;
  final int? creditLimitMinor;
  final BillingCycleDetails billing;
  final bool isActive;

  bool get isBank => kind == InstrumentKind.bankAccount;

  String get amountLabel => isBank ? 'Balance' : 'Owed';

  /// The amount as text, or null while there is nothing to show.
  String? get amountText => switch (balanceStatus) {
    BalanceStatus.unknown => 'Not set',
    _ when amountMinor == null => null,
    BalanceStatus.estimated => '≈ ${Money.format(amountMinor!, currency)}',
    BalanceStatus.known => Money.format(amountMinor!, currency),
  };

  String get semanticLabel {
    final number = maskedNumber;
    return [
      isBank ? 'Bank account card' : 'Credit card',
      if (institution.isNotEmpty) institution,
      if (name.isNotEmpty) name,
      if (accountKind != null) accountKind!.label,
      if (number != null) 'ending ${number.substring(number.length - 4)}',
      if (amountText != null) '${amountLabel.toLowerCase()} $amountText',
      if (!isActive) 'inactive',
    ].join(', ');
  }

  @override
  List<Object?> get props => [
    kind,
    currency,
    institution,
    institutionCode,
    name,
    accountKind,
    maskedNumber,
    amountMinor,
    balanceStatus,
    creditLimitMinor,
    billing,
    isActive,
  ];
}

IconData accountKindIcon(AccountKind kind) => switch (kind) {
  AccountKind.savings => Icons.savings_rounded,
  AccountKind.current => Icons.account_balance_wallet_rounded,
  AccountKind.cashWallet => Icons.payments_rounded,
  AccountKind.salary => Icons.work_rounded,
};

/// A drawn bank account card or credit card that follows [data] with small
/// transitions. Tapping it runs [onTap], or turns it over when [flippable].
class FinancialInstrumentPreview extends StatefulWidget {
  const FinancialInstrumentPreview({
    super.key,
    required this.data,
    this.focus,
    this.flippable = false,
    this.showBack = false,
    this.onTap,
    this.animateEntrance = false,
  });

  /// Width divided by height of the card.
  static const double aspectRatio = 340 / 214;

  final InstrumentPreviewData data;
  final InstrumentField? focus;
  final bool flippable;

  /// Which side faces the user; a change turns the card over.
  final bool showBack;
  final VoidCallback? onTap;
  final bool animateEntrance;

  @override
  State<FinancialInstrumentPreview> createState() =>
      _FinancialInstrumentPreviewState();
}

class _FinancialInstrumentPreviewState
    extends State<FinancialInstrumentPreview> {
  late bool _showBack = widget.showBack;

  static const Size _designSize = Size(340, 214);

  @override
  void didUpdateWidget(FinancialInstrumentPreview old) {
    super.didUpdateWidget(old);
    if (widget.showBack != old.showBack) _showBack = widget.showBack;
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final scheme = Theme.of(context).colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    final palette = data.isBank
        ? _Palette([
            scheme.primaryContainer,
            scheme.tertiaryContainer,
          ], scheme.onPrimaryContainer)
        : _Palette([
            scheme.inverseSurface,
            Color.lerp(scheme.inverseSurface, scheme.primary, 0.4)!,
          ], scheme.onInverseSurface);
    final onTap =
        widget.onTap ??
        (widget.flippable
            ? () => setState(() => _showBack = !_showBack)
            : null);

    Widget face(Widget child) => _CardShell(palette: palette, child: child);
    final front = face(
      data.isBank
          ? _BankFront(data, palette, widget.focus, widget.flippable)
          : _CreditFront(data, palette, widget.focus, widget.flippable),
    );
    final back = face(_Back(data, palette, widget.focus));

    Widget card = TweenAnimationBuilder<double>(
      tween: Tween(end: _showBack ? 1.0 : 0.0),
      duration: still ? Duration.zero : const Duration(milliseconds: 520),
      curve: Curves.easeInOutCubic,
      builder: (context, turn, _) => Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateX(turn * math.pi),
        child: turn > 0.5
            ? Transform(
                alignment: Alignment.center,
                transform: Matrix4.rotationX(math.pi),
                child: back,
              )
            : front,
      ),
    );
    card = AspectRatio(
      aspectRatio: FinancialInstrumentPreview.aspectRatio,
      child: FittedBox(
        child: SizedBox.fromSize(
          size: _designSize,
          child: MediaQuery.withNoTextScaling(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(_CardShell.radius),
                child: card,
              ),
            ),
          ),
        ),
      ),
    );
    if (!data.isActive) card = Opacity(opacity: 0.55, child: card);
    if (widget.animateEntrance && !still) {
      card = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeOutCubic,
        builder: (context, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 28 * (1 - value)),
            child: Transform.scale(scale: 0.94 + 0.06 * value, child: child),
          ),
        ),
        child: card,
      );
    }
    return Semantics(
      container: true,
      label: data.semanticLabel,
      button: onTap != null,
      onTap: onTap,
      hint: widget.flippable && widget.onTap == null
          ? 'Turns the card over'
          : null,
      child: ExcludeSemantics(child: card),
    );
  }
}

class _Palette {
  const _Palette(this.surface, this.ink);

  final List<Color> surface;
  final Color ink;

  Color get faint => ink.withValues(alpha: 0.68);

  TextStyle text(double size, {FontWeight weight = FontWeight.w500}) =>
      TextStyle(
        color: ink,
        fontSize: size,
        fontWeight: weight,
        height: 1.15,
        decoration: TextDecoration.none,
      );
}

class _CardShell extends StatelessWidget {
  const _CardShell({required this.palette, required this.child});

  static const double radius = 22;

  final _Palette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: palette.surface,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.18),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        // A soft light falling across the surface.
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: const Alignment(-1, -1.4),
            end: const Alignment(0.6, 1),
            colors: [
              Colors.white.withValues(alpha: 0.16),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.55],
          ),
        ),
        child: Padding(padding: const EdgeInsets.all(20), child: child),
      ),
    ),
  );
}

/// Marks the part of the card the current input is about.
class _Spot extends StatelessWidget {
  const _Spot({required this.active, required this.ink, required this.child});

  final bool active;
  final Color ink;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240),
    curve: Curves.easeOut,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    decoration: BoxDecoration(
      color: ink.withValues(alpha: active ? 0.12 : 0),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: ink.withValues(alpha: active ? 0.55 : 0)),
    ),
    child: child,
  );
}

/// Text that fades to its next value instead of jumping.
class _Morph extends StatelessWidget {
  const _Morph(this.text, this.style, {this.alignment = Alignment.centerLeft});

  final String text;
  final TextStyle style;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260),
    layoutBuilder: (current, previous) =>
        Stack(alignment: alignment, children: [...previous, ?current]),
    child: Text(
      text,
      key: ValueKey(text),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount(this.data, this.palette, {required this.size});

  final InstrumentPreviewData data;
  final _Palette palette;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = palette.text(size, weight: FontWeight.w700);
    final amount = data.amountMinor;
    if (amount == null || data.balanceStatus == BalanceStatus.unknown) {
      return _Morph(
        data.amountText ?? '—',
        style.copyWith(color: palette.faint),
      );
    }
    final prefix = data.balanceStatus == BalanceStatus.estimated ? '≈ ' : '';
    return TweenAnimationBuilder<int>(
      tween: IntTween(end: amount),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => Text(
        '$prefix${Money.format(value, data.currency)}',
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.data, this.palette, this.focus, this.placeholder);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;
  final String placeholder;

  @override
  Widget build(BuildContext context) {
    final style = palette
        .text(17, weight: FontWeight.w600)
        .copyWith(
          letterSpacing: 2,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return _Spot(
      active: focus == InstrumentField.number,
      ink: palette.ink,
      child: _Morph(
        data.maskedNumber ?? placeholder,
        data.maskedNumber == null
            ? style.copyWith(color: palette.faint)
            : style,
      ),
    );
  }
}

class _FlipHint extends StatelessWidget {
  const _FlipHint(this.palette);

  final _Palette palette;

  @override
  Widget build(BuildContext context) =>
      Icon(Icons.flip_rounded, size: 16, color: palette.faint);
}

class _InstitutionMark extends StatelessWidget {
  const _InstitutionMark({
    required this.symbol,
    required this.size,
    required this.palette,
    required this.fallback,
  });

  final String? symbol;
  final double size;
  final _Palette palette;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final asset = symbol;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      padding: asset == null ? null : EdgeInsets.all(size * 0.16),
      decoration: BoxDecoration(
        color: asset == null
            ? palette.ink.withValues(alpha: 0.12)
            : Colors.white,
        shape: BoxShape.circle,
      ),
      child: asset == null
          ? fallback
          : SvgPicture.asset(
              asset,
              fit: BoxFit.contain,
              placeholderBuilder: (_) => fallback,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _BankFront extends StatelessWidget {
  const _BankFront(this.data, this.palette, this.focus, this.flippable);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;
  final bool flippable;

  @override
  Widget build(BuildContext context) {
    final kind = data.accountKind;
    final initials = Institutions.initials(data.institution);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _InstitutionMark(
              symbol: data.bank?.symbolAsset,
              size: 38,
              palette: palette,
              fallback: initials.isEmpty
                  ? Icon(
                      kind == AccountKind.cashWallet
                          ? Icons.payments_rounded
                          : Icons.account_balance_rounded,
                      size: 20,
                      color: palette.ink,
                    )
                  : _Morph(
                      initials,
                      palette.text(14, weight: FontWeight.w700),
                      alignment: Alignment.center,
                    ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _Spot(
                active: focus == InstrumentField.institution,
                ink: palette.ink,
                child: _Morph(
                  data.institution.isEmpty
                      ? (kind == AccountKind.cashWallet ? 'Cash' : 'Your bank')
                      : data.institution,
                  palette
                      .text(16, weight: FontWeight.w700)
                      .copyWith(
                        color: data.institution.isEmpty ? palette.faint : null,
                      ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _TypeBadge(kind, palette, focus == InstrumentField.type),
          ],
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(child: _Number(data, palette, focus, 'XXXXXX ····')),
            if (flippable) _FlipHint(palette),
          ],
        ),
        const Spacer(),
        _Spot(
          active: focus == InstrumentField.amount,
          ink: palette.ink,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BALANCE',
                      style: palette
                          .text(10)
                          .copyWith(color: palette.faint, letterSpacing: 1.2),
                    ),
                    const SizedBox(height: 3),
                    _Amount(data, palette, size: 24),
                  ],
                ),
              ),
              Text(
                data.currency,
                style: palette.text(12).copyWith(color: palette.faint),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TypeBadge extends StatelessWidget {
  const _TypeBadge(this.kind, this.palette, this.active);

  final AccountKind? kind;
  final _Palette palette;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 260),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: 0.85, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: AnimatedContainer(
        key: ValueKey(kind),
        duration: still ? Duration.zero : const Duration(milliseconds: 240),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: palette.ink.withValues(alpha: active ? 0.22 : 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: palette.ink.withValues(alpha: active ? 0.55 : 0),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              kind == null ? Icons.more_horiz_rounded : accountKindIcon(kind!),
              size: 14,
              color: palette.ink,
            ),
            if (kind != null) ...[
              const SizedBox(width: 5),
              Text(
                kind!.label,
                style: palette.text(12, weight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CreditFront extends StatelessWidget {
  const _CreditFront(this.data, this.palette, this.focus, this.flippable);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;
  final bool flippable;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          if (data.bank?.symbolAsset case final symbol?) ...[
            _InstitutionMark(
              symbol: symbol,
              size: 30,
              palette: palette,
              fallback: const SizedBox.shrink(),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: _Spot(
              active: focus == InstrumentField.institution,
              ink: palette.ink,
              child: _Morph(
                data.institution.isEmpty
                    ? 'ISSUER'
                    : data.institution.toUpperCase(),
                palette
                    .text(15, weight: FontWeight.w800)
                    .copyWith(
                      letterSpacing: 1.6,
                      color: data.institution.isEmpty ? palette.faint : null,
                    ),
              ),
            ),
          ),
          Icon(
            flippable ? Icons.flip_rounded : Icons.contactless_outlined,
            size: flippable ? 16 : 22,
            color: palette.faint,
          ),
        ],
      ),
      const Spacer(),
      const Padding(
        padding: EdgeInsets.only(left: 6),
        child: SizedBox(
          width: 42,
          height: 30,
          child: CustomPaint(painter: _ChipPainter()),
        ),
      ),
      const SizedBox(height: 8),
      _Number(data, palette, focus, 'XXXX XXXX XXXX ····'),
      const Spacer(),
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _Spot(
              active: focus == InstrumentField.name,
              ink: palette.ink,
              child: _Morph(
                data.name.isEmpty ? 'Card name' : data.name,
                palette
                    .text(13, weight: FontWeight.w600)
                    .copyWith(color: data.name.isEmpty ? palette.faint : null),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _Spot(
            active: focus == InstrumentField.amount,
            ink: palette.ink,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'OWED',
                  style: palette
                      .text(10)
                      .copyWith(color: palette.faint, letterSpacing: 1.2),
                ),
                const SizedBox(height: 3),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: _Amount(data, palette, size: 20),
                ),
              ],
            ),
          ),
        ],
      ),
    ],
  );
}

/// A generic contact chip.
class _ChipPainter extends CustomPainter {
  const _ChipPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final body = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF2DFA0), Color(0xFFC49A3C), Color(0xFFEBD38A)],
        ).createShader(rect),
    );
    final line = Paint()
      ..color = const Color(0x66503A0A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final third = size.width / 3;
    canvas
      ..drawLine(Offset(third, 0), Offset(third, size.height), line)
      ..drawLine(Offset(third * 2, 0), Offset(third * 2, size.height), line)
      ..drawLine(
        Offset(0, size.height / 2),
        Offset(third, size.height / 2),
        line,
      )
      ..drawLine(
        Offset(third * 2, size.height / 2),
        Offset(size.width, size.height / 2),
        line,
      );
  }

  @override
  bool shouldRepaint(_ChipPainter old) => false;
}

class _Back extends StatelessWidget {
  const _Back(this.data, this.palette, this.focus);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;

  static String _day(int? day) => day == null ? 'Not set' : 'Day $day';

  @override
  Widget build(BuildContext context) {
    final limit = data.creditLimitMinor;
    final rows = data.isBank
        ? [
            ('Type', data.accountKind?.label ?? 'Not set'),
            ('Currency', data.currency),
            (
              'Balance',
              switch (data.balanceStatus) {
                BalanceStatus.known => 'Exact',
                BalanceStatus.estimated => 'Estimated',
                BalanceStatus.unknown => 'Not set',
              },
            ),
          ]
        : [
            ('Statement', _day(data.billing.statementDay)),
            ('Payment due', _day(data.billing.paymentDueDay)),
            (
              'Credit limit',
              limit == null ? 'Not set' : Money.format(limit, data.currency),
            ),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          data.isBank ? 'ACCOUNT DETAILS' : 'BILLING',
          style: palette
              .text(11, weight: FontWeight.w700)
              .copyWith(color: palette.faint, letterSpacing: 1.4),
        ),
        const SizedBox(height: 8),
        _Spot(
          active: focus == InstrumentField.billing,
          ink: palette.ink,
          child: Column(
            children: [
              for (final (label, value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: palette
                              .text(13)
                              .copyWith(color: palette.faint),
                        ),
                      ),
                      _Morph(
                        value,
                        palette.text(14, weight: FontWeight.w600),
                        alignment: Alignment.centerRight,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const Spacer(),
        Row(
          children: [
            Icon(Icons.lock_outline_rounded, size: 13, color: palette.faint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Only the last 4 digits are kept',
                style: palette.text(11).copyWith(color: palette.faint),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
