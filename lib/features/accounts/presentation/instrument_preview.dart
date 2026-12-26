import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../domain/bank_account.dart';
import '../domain/bank_catalogue.dart';
import '../domain/credit_card.dart';
import '../domain/institutions.dart';
import 'instrument_setup_cubit.dart';

/// The part of the card an input is currently about.
enum InstrumentField { institution, name, number, type }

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
  final bool isActive;

  bool get isBank => kind == InstrumentKind.bankAccount;

  String get semanticLabel {
    final number = maskedNumber;
    return [
      isBank ? 'Bank account card' : 'Credit card',
      if (institution.isNotEmpty) institution,
      if (name.isNotEmpty) name,
      if (accountKind != null) accountKind!.label,
      if (number != null) 'ending ${number.substring(number.length - 4)}',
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
/// transitions. Tapping it runs [onTap].
class FinancialInstrumentPreview extends StatelessWidget {
  const FinancialInstrumentPreview({
    super.key,
    required this.data,
    this.focus,
    this.onTap,
    this.animateEntrance = false,
  });

  /// Width divided by height of the card.
  static const double aspectRatio = 340 / 214;

  static const Size _designSize = Size(340, 214);

  final InstrumentPreviewData data;
  final InstrumentField? focus;
  final VoidCallback? onTap;
  final bool animateEntrance;

  @override
  Widget build(BuildContext context) {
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

    Widget card = AspectRatio(
      aspectRatio: aspectRatio,
      child: FittedBox(
        child: SizedBox.fromSize(
          size: _designSize,
          child: MediaQuery.withNoTextScaling(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(_CardShell.radius),
                child: _CardShell(
                  palette: palette,
                  child: data.isBank
                      ? _BankFront(data, palette, focus)
                      : _CreditFront(data, palette, focus),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!data.isActive) card = Opacity(opacity: 0.55, child: card);
    if (animateEntrance && !still) {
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
  const _BankFront(this.data, this.palette, this.focus);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;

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
          ],
        ),
        const Spacer(),
        _Number(data, palette, focus, 'XXXXXX ····'),
        const Spacer(),
        Row(
          children: [
            _TypeBadge(kind, palette, focus == InstrumentField.type),
            const Spacer(),
            Text(
              data.currency,
              style: palette.text(12).copyWith(color: palette.faint),
            ),
          ],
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
  const _CreditFront(this.data, this.palette, this.focus);

  final InstrumentPreviewData data;
  final _Palette palette;
  final InstrumentField? focus;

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
          Icon(Icons.contactless_outlined, size: 22, color: palette.faint),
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
          Text(
            data.currency,
            style: palette.text(12).copyWith(color: palette.faint),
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
