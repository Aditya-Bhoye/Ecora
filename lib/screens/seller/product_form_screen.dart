import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../widgets/common.dart';

class ProductFormScreen extends StatefulWidget {
  final String? id;
  const ProductFormScreen({super.key, this.id});
  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  final _price = TextEditingController();
  final _mrp = TextEditingController();
  final _stock = TextEditingController();
  final _materials = TextEditingController();
  final _carbon = TextEditingController();
  // Real size in cm, for "View in your room"
  final _w = TextEditingController(), _h = TextEditingController(), _d = TextEditingController();
  String _loadedSize = '';
  bool _sizeEstimated = false;
  String? _categoryId, _status;
  List<String> _images = [];
  EcoAttributes _eco = EcoAttributes();
  List<Category> _categories = [];
  List<String> _certs = [];
  bool _loading = true, _uploading = false, _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        api.rpc('list_categories'),
        api.rpc('product_meta'),
        if (widget.id != null) api.rpc('get_product', {'p_id': widget.id}),
      ]);
      _categories = (r[0]['categories'] as List).map((c) => Category.fromJson(c)).toList();
      _certs = List<String>.from(r[1]['certifications']);
      if (widget.id != null) {
        final p = Product.fromJson(r[2]['product']);
        _status = p.status;
        _title.text = p.title;
        _desc.text = p.description;
        _price.text = _num(p.price);
        _mrp.text = p.mrp > p.price ? _num(p.mrp) : '';
        _stock.text = '${p.stock}';
        _categoryId = p.categoryId;
        _images = [...p.images];
        _eco = p.eco;
        _materials.text = p.eco.materials;
        _carbon.text = p.eco.carbonFootprintKg == null ? '' : _num(p.eco.carbonFootprintKg!);
        if (p.hasSize) {
          _w.text = _num(p.widthCm!);
          _h.text = _num(p.heightCm!);
          _d.text = p.depthCm == null ? '' : _num(p.depthCm!);
          _sizeEstimated = p.sizeEstimated;
        }
        _loadedSize = _sizeKey;
      }
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _num(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  Future<void> _pickImages() async {
    final remaining = 5 - _images.length;
    final picked = await ImagePicker().pickMultiImage(imageQuality: 70, maxWidth: 1600, limit: remaining < 2 ? 2 : remaining);
    if (picked.isEmpty) return;
    setState(() => _uploading = true);
    try {
      final urls = await api.uploadImages(picked.take(remaining).toList());
      setState(() => _images.addAll(urls));
    } catch (e) {
      if (mounted) showSnack(context, 'Upload failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    final price = double.tryParse(_price.text.trim());
    final mrp = _mrp.text.trim().isEmpty ? null : double.tryParse(_mrp.text.trim());
    final stock = int.tryParse(_stock.text.trim());
    String? err;
    if (_title.text.trim().isEmpty || _desc.text.trim().isEmpty) {
      err = 'Title and description are required';
    } else if (price == null || price <= 0) {
      err = 'Enter a price greater than 0';
    } else if (mrp != null && mrp < price) {
      err = 'MRP cannot be less than the selling price';
    } else if (stock == null || stock < 0) {
      err = 'Enter available stock quantity';
    } else if (_categoryId == null) {
      err = 'Please choose a category';
    } else if (_images.isEmpty) {
      err = 'Add at least one product photo';
    }
    if (err != null) return showSnack(context, err, error: true);

    _eco.materials = _materials.text.trim();
    _eco.carbonFootprintKg = double.tryParse(_carbon.text.trim());
    final w = double.tryParse(_w.text.trim()), h = double.tryParse(_h.text.trim()), d = double.tryParse(_d.text.trim());
    if ((w == null) != (h == null)) return showSnack(context, 'Enter both width and height (cm), or leave the size empty', error: true);
    final payload = {
      'title': _title.text.trim(),
      'description': _desc.text.trim(),
      'price': price,
      'mrp': ?mrp,
      'stock': stock,
      'category': _categoryId,
      'images': _images,
      'ecoAttributes': _eco.toJson(),
      // Only when changed: a new size rebuilds the AR model
      if (_sizeKey != _loadedSize && w != null && h != null) 'dimensions': {'width': w, 'height': h, 'depth': ?d},
    };

    setState(() => _saving = true);
    try {
      if (widget.id != null) {
        await api.rpc('update_product', {'p_id': widget.id, 'p_data': payload});
      } else {
        await api.rpc('create_product', {'p_data': payload});
      }
      if (!mounted) return;
      showSnack(context, widget.id != null ? 'Product updated. Pending admin approval.' : 'Product submitted for approval');
      context.pop(true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _chip(String label, bool on, VoidCallback onTap) => ChoiceChip(
    label: Text(label, style: TextStyle(color: on ? Colors.white : AppColors.text)),
    selected: on,
    onSelected: (_) => onTap(),
  );

  String get _sizeKey => '${_w.text.trim()}|${_h.text.trim()}|${_d.text.trim()}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.id != null ? 'Edit product' : 'Add product')),
      body: _loading
          ? const Loading()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_status == 'approved')
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: AppColors.warningLight, borderRadius: BorderRadius.circular(10)),
                    child: const Text(
                      'Editing details (other than stock) sends the product back for approval.',
                      style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
                    ),
                  ),
                SectionCard(
                  title: 'Photos',
                  trailing: Text('${_images.length}/5', style: const TextStyle(color: AppColors.muted)),
                  child: SizedBox(
                    height: 84,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final img in _images)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Stack(
                              children: [
                                NetImage(img, width: 84, height: 84, radius: 10),
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: GestureDetector(
                                    onTap: () => setState(() => _images.remove(img)),
                                    child: const CircleAvatar(
                                      radius: 10,
                                      backgroundColor: Colors.black54,
                                      child: Icon(Icons.close, size: 14, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_images.length < 5)
                          InkWell(
                            onTap: _uploading ? null : _pickImages,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 84,
                              decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.primary, width: 1.5),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _uploading
                                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.add_a_photo, color: AppColors.primary),
                                  const SizedBox(height: 4),
                                  Text(
                                    _uploading ? 'Uploading' : 'Add',
                                    style: const TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SectionCard(
                  title: 'Details',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _title,
                        decoration: const InputDecoration(labelText: 'Title *', hintText: 'e.g. Bamboo Toothbrush (Pack of 4)'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _desc,
                        maxLines: 4,
                        decoration: const InputDecoration(labelText: 'Description *', hintText: 'What makes it eco-friendly?'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _price,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'Price ₹ *'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _mrp,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'MRP ₹'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _stock,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Stock *'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Text('Category *', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [for (final c in _categories) _chip(c.name, _categoryId == c.id, () => setState(() => _categoryId = c.id))],
                      ),
                    ],
                  ),
                ),
                SectionCard(
                  title: 'Eco credentials',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _switch('Recyclable', _eco.recyclable, (v) => _eco.recyclable = v),
                      _switch('Biodegradable', _eco.biodegradable, (v) => _eco.biodegradable = v),
                      _switch('Plastic-free packaging', _eco.plasticFree, (v) => _eco.plasticFree = v),
                      _switch('Made locally', _eco.locallyMade, (v) => _eco.locallyMade = v),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _materials,
                        decoration: const InputDecoration(labelText: 'Materials', hintText: 'e.g. Organic cotton, bamboo'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _carbon,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Carbon footprint (kg CO₂e per unit)', hintText: 'optional'),
                      ),
                      const SizedBox(height: 14),
                      const Text('Size (cm)', style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        _sizeEstimated
                            ? 'This is a typical size we filled in. Enter the real size so "View in your room" is exact.'
                            : 'Used for "View in your room", so buyers see it at real size.',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (final (c, label) in [(_w, 'Width'), (_h, 'Height'), (_d, 'Depth')]) ...[
                            if (c != _w) const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: c,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(labelText: label, hintText: 'cm'),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Text('Certifications', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final c in _certs)
                            _chip(
                              c,
                              _eco.certifications.contains(c),
                              () => setState(() {
                                _eco.certifications.contains(c) ? _eco.certifications.remove(c) : _eco.certifications.add(c);
                              }),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: _saving || _uploading ? null : _save,
                  child: Text(_saving ? 'Saving…' : (widget.id != null ? 'Save changes' : 'Submit for approval')),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _switch(String label, bool value, void Function(bool) set) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label, style: const TextStyle(fontSize: 15)),
    value: value,
    activeThumbColor: Colors.white,
    activeTrackColor: AppColors.primary,
    onChanged: (v) => setState(() => set(v)),
  );
}
