import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/presentation/widgets/app_labeled_field.dart';
import '../../domain/entities/phone_country.dart';
import '../providers/auth_flow_provider.dart';
import '../widgets/phone_country_button.dart';
import '../widgets/phone_number_formatter.dart';
import '../widgets/phone_number_view.dart';

/// S03 · Phone number — Figma node 1018:7865. US (+1) or India (+91).
class PhoneNumberScreen extends StatelessWidget {
  const PhoneNumberScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AuthFlowProvider>.value(
      value: sl<AuthFlowProvider>(),
      child: const _PhoneNumberBody(),
    );
  }
}

class _PhoneNumberBody extends StatefulWidget {
  const _PhoneNumberBody();

  @override
  State<_PhoneNumberBody> createState() => _PhoneNumberBodyState();
}

class _PhoneNumberBodyState extends State<_PhoneNumberBody> {
  late final TextEditingController _controller = () {
    final flow = context.read<AuthFlowProvider>();
    return TextEditingController(
      text: flow.country.formatField(flow.phoneDigits),
    );
  }();

  @override
  void initState() {
    super.initState();
    // Which countries are on (server switch); the field follows if the
    // current one was turned off.
    final flow = context.read<AuthFlowProvider>();
    flow.loadPhoneCountries().then((_) {
      if (!mounted) return;
      final text = flow.country.formatField(flow.phoneDigits);
      if (_controller.text != text) _controller.text = text;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _sendOtp() {
    FocusScope.of(context).unfocus();
    Navigator.pushNamed(context, AppRoutes.otp);
  }

  /// Switches the country, keeping the digits typed so far.
  void _setCountry(PhoneCountry country) {
    final flow = context.read<AuthFlowProvider>();
    final digits = country.digitsOfField(flow.phoneDigits);
    flow
      ..setCountry(country)
      ..setPhoneDigits(digits);
    final text = country.formatField(digits);
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final flow = context.watch<AuthFlowProvider>();
    final country = flow.country;

    return PhoneNumberView(
      onSendOtp: flow.isPhoneValid ? _sendOtp : null,
      field: AppLabeledField(
        // Rebuilt per country so the formatter and hint switch with it.
        key: ValueKey(country.iso),
        label: 'Mobile number',
        hint: country.fieldHint,
        controller: _controller,
        large: true,
        autofocus: true,
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.done,
        leading: PhoneCountryButton(
          country: country,
          countries: flow.countries,
          onChanged: _setCountry,
        ),
        inputFormatters: [country.formatter],
        onChanged: (text) => context.read<AuthFlowProvider>().setPhoneDigits(
          country.digitsOfField(text),
        ),
      ),
    );
  }
}
