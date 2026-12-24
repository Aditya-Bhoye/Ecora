import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/location_provider.dart';
import '../../widgets/common.dart';

class AddressFormScreen extends StatefulWidget {
  const AddressFormScreen({super.key});
  @override
  State<AddressFormScreen> createState() => _AddressFormScreenState();
}

class _AddressFormScreenState extends State<AddressFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: context.read<AuthProvider>().user?.name);
  late final _phone = TextEditingController(text: context.read<AuthProvider>().user?.phone);
  final _line1 = TextEditingController();
  final _line2 = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _pincode = TextEditingController();
  late bool _isDefault = context.read<AuthProvider>().user?.addresses.isEmpty ?? true;
  bool _busy = false;

  /// Fills street, area, city, state and pincode from the phone's location.
  Future<void> _useCurrentLocation() async {
    final loc = context.read<LocationProvider>();
    final place = await loc.request();
    if (!mounted) return;
    if (place == null) {
      if (loc.status == LocationStatus.deniedForever || loc.status == LocationStatus.serviceOff) {
        if (await confirm(context, 'Location unavailable', message: 'Turn on location for Ecora in Settings.', ok: 'Open settings')) {
          await loc.openSettings();
        }
      } else {
        showSnack(context, 'Could not get your location. Please enter the address.', error: true);
      }
      return;
    }
    setState(() {
      if (place.street.isNotEmpty) _line1.text = place.street;
      if (place.area.isNotEmpty) _line2.text = place.area;
      if (place.city.isNotEmpty) _city.text = place.city;
      if (place.state.isNotEmpty) _state.text = place.state;
      if (place.pincode.isNotEmpty) _pincode.text = place.pincode;
    });
    showSnack(context, 'Filled from your location. Add your flat / house number.');
  }

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final data = await api.rpc('add_address', {
        'p_full_name': _name.text.trim(),
        'p_phone': _phone.text.trim(),
        'p_line1': _line1.text.trim(),
        'p_line2': _line2.text.trim(),
        'p_city': _city.text.trim(),
        'p_state': _state.text.trim(),
        'p_pincode': _pincode.text.trim(),
        'p_is_default': _isDefault,
      });
      if (!mounted) return;
      context.read<AuthProvider>().setAddresses((data['addresses'] as List).map((a) => Address.fromJson(a)).toList());
      context.pop(true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(TextEditingController c, String label, {TextInputType? type, String? Function(String?)? validator, int? maxLength}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: c,
      keyboardType: type,
      maxLength: maxLength,
      validator: validator,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add address')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Builder(
              builder: (context) {
                final busy = context.watch<LocationProvider>().busy;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : _useCurrentLocation,
                    icon: busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.my_location_rounded),
                    label: Text(busy ? 'Finding you…' : 'Use current location'),
                  ),
                );
              },
            ),
            _field(_name, 'Full name *', validator: _required),
            _field(_phone, 'Mobile number *', type: TextInputType.phone, validator: _required),
            _field(_line1, 'Flat, house no., building, street *', validator: _required),
            _field(_line2, 'Area, landmark'),
            Row(
              children: [
                Expanded(child: _field(_city, 'City *', validator: _required)),
                const SizedBox(width: 12),
                Expanded(
                  child: _field(
                    _pincode,
                    'Pincode *',
                    type: TextInputType.number,
                    maxLength: 6,
                    validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : '6 digits',
                  ),
                ),
              ],
            ),
            _field(_state, 'State *', validator: _required),
            CheckboxListTile(
              value: _isDefault,
              onChanged: (v) => setState(() => _isDefault = v ?? false),
              title: const Text('Make this my default address'),
              activeColor: AppColors.primary,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save address')),
          ],
        ),
      ),
    );
  }
}
