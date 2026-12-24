// Plain data classes mirroring the API's JSON.

double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
double? _dn(dynamic v) => v == null ? null : _d(v);
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime _date(dynamic v) => v == null ? DateTime.now() : DateTime.parse(v as String);

/// Refs may arrive as a populated object or a bare id string.
String _refId(dynamic v) => v is Map ? (v['_id'] ?? '').toString() : (v ?? '').toString();

class Category {
  final String id, name, slug, icon;
  Category({required this.id, required this.name, required this.slug, required this.icon});
  factory Category.fromJson(Map<String, dynamic> j) => Category(id: j['_id'], name: j['name'], slug: j['slug'], icon: j['icon'] ?? 'leaf');
}

class EcoAttributes {
  String materials;
  List<String> certifications;
  bool recyclable, biodegradable, plasticFree, locallyMade;
  double? carbonFootprintKg;

  EcoAttributes({
    this.materials = '',
    List<String>? certifications,
    this.recyclable = false,
    this.biodegradable = false,
    this.plasticFree = false,
    this.locallyMade = false,
    this.carbonFootprintKg,
  }) : certifications = certifications ?? [];

  factory EcoAttributes.fromJson(Map<String, dynamic>? j) {
    if (j == null) return EcoAttributes();
    return EcoAttributes(
      materials: j['materials'] ?? '',
      certifications: List<String>.from(j['certifications'] ?? const []),
      recyclable: j['recyclable'] == true,
      biodegradable: j['biodegradable'] == true,
      plasticFree: j['plasticFree'] == true,
      locallyMade: j['locallyMade'] == true,
      carbonFootprintKg: j['carbonFootprintKg'] == null ? null : _d(j['carbonFootprintKg']),
    );
  }

  Map<String, dynamic> toJson() => {
    'materials': materials,
    'certifications': certifications,
    'recyclable': recyclable,
    'biodegradable': biodegradable,
    'plasticFree': plasticFree,
    'locallyMade': locallyMade,
    if (carbonFootprintKg != null) 'carbonFootprintKg': carbonFootprintKg,
  };
}

class Product {
  final String id, title, description, status;
  final double price, mrp;
  final int stock, ratingCount;
  final double ratingAvg;
  final List<String> images;
  final String categoryId, categoryName, categorySlug;
  final String sellerId, sellerName;
  final EcoAttributes eco;
  final int ecoScore;
  final String? rejectionReason;

  /// Real-world size in cm (width, height, depth); [sizeEstimated] when it is a typical size, not the seller's.
  final double? widthCm, heightCm, depthCm;
  final bool sizeEstimated;

  /// Transparent cut-out of the product photo (made by tools/make-ar-models.js; not used by the app yet).
  final String? cutout;

  Product({
    required this.id,
    required this.title,
    required this.description,
    required this.status,
    required this.price,
    required this.mrp,
    required this.stock,
    required this.ratingAvg,
    required this.ratingCount,
    required this.images,
    required this.categoryId,
    required this.categoryName,
    this.categorySlug = '',
    required this.sellerId,
    required this.sellerName,
    required this.eco,
    this.ecoScore = 0,
    this.rejectionReason,
    this.widthCm,
    this.heightCm,
    this.depthCm,
    this.sizeEstimated = false,
    this.cutout,
  });

  bool get hasSize => widthCm != null && heightCm != null;

  /// "30 × 2 × 20 cm", or null when no size is known.
  String? get sizeLabel {
    if (!hasSize) return null;
    String f(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    return '${[f(widthCm!), f(heightCm!), if (depthCm != null) f(depthCm!)].join(' × ')} cm';
  }

  String? get image => images.isEmpty ? null : images.first;

  /// The same shape [Product.fromJson] reads, for caching products on the device.
  Map<String, dynamic> toJson() => {
    '_id': id,
    'title': title,
    'description': description,
    'status': status,
    'price': price,
    'mrp': mrp,
    'stock': stock,
    'ratingAvg': ratingAvg,
    'ratingCount': ratingCount,
    'images': images,
    'category': {'_id': categoryId, 'name': categoryName, 'slug': categorySlug},
    'seller': {'_id': sellerId, 'name': sellerName},
    'ecoAttributes': eco.toJson(),
    'ecoScore': ecoScore,
    if (hasSize) 'dimensions': {'width': widthCm, 'height': heightCm, 'depth': depthCm, 'estimated': sizeEstimated},
    'cutout': ?cutout,
  };

  factory Product.fromJson(Map<String, dynamic> j) {
    final cat = j['category'];
    final seller = j['seller'];
    String sellerName = '';
    if (seller is Map) {
      sellerName = (seller['sellerInfo'] is Map ? seller['sellerInfo']['storeName'] : null) ?? seller['name'] ?? '';
    }
    return Product(
      id: j['_id'],
      title: j['title'] ?? '',
      description: j['description'] ?? '',
      status: j['status'] ?? 'approved',
      price: _d(j['price']),
      mrp: _d(j['mrp'] ?? j['price']),
      stock: _i(j['stock']),
      ratingAvg: _d(j['ratingAvg']),
      ratingCount: _i(j['ratingCount']),
      images: List<String>.from(j['images'] ?? const []),
      categoryId: _refId(cat),
      categoryName: cat is Map ? (cat['name'] ?? '') : '',
      categorySlug: cat is Map ? (cat['slug'] ?? '') : '',
      sellerId: _refId(seller),
      sellerName: sellerName,
      eco: EcoAttributes.fromJson(j['ecoAttributes'] as Map<String, dynamic>?),
      ecoScore: _i(j['ecoScore']),
      widthCm: j['dimensions'] is Map ? _dn(j['dimensions']['width']) : null,
      heightCm: j['dimensions'] is Map ? _dn(j['dimensions']['height']) : null,
      depthCm: j['dimensions'] is Map ? _dn(j['dimensions']['depth']) : null,
      sizeEstimated: j['dimensions'] is Map && j['dimensions']['estimated'] == true,
      cutout: j['cutout'],
      rejectionReason: j['rejectionReason'],
    );
  }
}

/// An active coupon from `list_coupons`; [saving] is null (with a [reason]) when it does not apply to the subtotal asked about.
class Coupon {
  final String code, title, description;
  final double minOrder;
  final double? saving;
  final String? reason;
  Coupon.fromJson(Map<String, dynamic> j)
    : code = j['code'],
      title = j['title'] ?? '',
      description = j['description'] ?? '',
      minOrder = _d(j['minOrder']),
      saving = (j['saving'] as num?)?.toDouble(),
      reason = j['reason'];

  bool get usable => saving != null;
}

class Address {
  final String id, fullName, phone, line1, line2, city, state, pincode;
  final bool isDefault;
  Address({
    this.id = '',
    required this.fullName,
    required this.phone,
    required this.line1,
    this.line2 = '',
    required this.city,
    required this.state,
    required this.pincode,
    this.isDefault = false,
  });

  factory Address.fromJson(Map<String, dynamic> j) => Address(
    id: j['_id'] ?? '',
    fullName: j['fullName'] ?? '',
    phone: j['phone'] ?? '',
    line1: j['line1'] ?? '',
    line2: j['line2'] ?? '',
    city: j['city'] ?? '',
    state: j['state'] ?? '',
    pincode: j['pincode'] ?? '',
    isDefault: j['isDefault'] == true,
  );

  String get oneLine => [line1, if (line2.isNotEmpty) line2, city, '$state - $pincode'].join(', ');
}

class User {
  final String id, name, email, role;
  final String? phone, storeName, avatarUrl;
  final bool verified, isActive;
  final List<Address> addresses;
  final DateTime createdAt;

  User({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.phone,
    this.storeName,
    this.avatarUrl,
    this.verified = false,
    this.isActive = true,
    this.addresses = const [],
    required this.createdAt,
  });

  bool get isSeller => role == 'seller';
  bool get isAdmin => role == 'admin';

  factory User.fromJson(Map<String, dynamic> j) {
    final si = j['sellerInfo'] as Map<String, dynamic>?;
    return User(
      id: j['_id'],
      name: j['name'] ?? '',
      email: j['email'] ?? '',
      role: j['role'] ?? 'buyer',
      phone: j['phone'],
      storeName: si?['storeName'],
      avatarUrl: j['avatarUrl'],
      verified: si?['verified'] == true,
      isActive: j['isActive'] != false,
      addresses: (j['addresses'] as List? ?? []).map((a) => Address.fromJson(a)).toList(),
      createdAt: _date(j['createdAt']),
    );
  }

  User copyWith({List<Address>? addresses}) => User(
    id: id,
    name: name,
    email: email,
    role: role,
    phone: phone,
    storeName: storeName,
    avatarUrl: avatarUrl,
    verified: verified,
    isActive: isActive,
    addresses: addresses ?? this.addresses,
    createdAt: createdAt,
  );
}

class CartItem {
  final Product product;
  final int qty;
  CartItem(this.product, this.qty);
}

class Cart {
  final List<CartItem> items;
  final double subtotal;
  final int count;
  const Cart({this.items = const [], this.subtotal = 0, this.count = 0});

  factory Cart.fromJson(Map<String, dynamic> j) => Cart(
    items: (j['items'] as List? ?? []).where((i) => i['product'] is Map).map((i) => CartItem(Product.fromJson(i['product']), _i(i['qty']))).toList(),
    subtotal: _d(j['subtotal']),
    count: _i(j['count']),
  );
}

class OrderItem {
  final String productId, sellerId, title, image;
  final double price;
  final int qty;
  OrderItem({required this.productId, required this.sellerId, required this.title, required this.image, required this.price, required this.qty});
  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
    productId: _refId(j['product']),
    sellerId: _refId(j['seller']),
    title: j['title'] ?? '',
    image: j['image'] ?? '',
    price: _d(j['price']),
    qty: _i(j['qty']),
  );
}

class StatusEvent {
  final String status;
  final DateTime at;
  StatusEvent(this.status, this.at);
}

class Order {
  final String id, buyerId, buyerName, paymentMethod, paymentStatus, status;
  final String? paymentId;
  final List<OrderItem> items;
  final Address address;
  final double subtotal, shipping, discount, total;
  final String? coupon;

  /// Sent as a gift: no prices in the parcel, optional note from the buyer.
  final bool gift;
  final String? giftNote;
  final double? sellerTotal;

  /// Seller view only: other sellers also have items in this order.
  final bool otherSellers;
  final List<StatusEvent> history;
  final DateTime createdAt;

  Order({
    required this.id,
    required this.buyerId,
    required this.buyerName,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.status,
    this.paymentId,
    required this.items,
    required this.address,
    required this.subtotal,
    required this.shipping,
    this.discount = 0,
    this.coupon,
    this.gift = false,
    this.giftNote,
    required this.total,
    this.sellerTotal,
    this.otherSellers = false,
    required this.history,
    required this.createdAt,
  });

  bool get isCancelled => status == 'cancelled';
  bool get awaitingPayment => paymentMethod == 'online' && paymentStatus != 'paid' && !isCancelled;
  DateTime? timeOf(String s) {
    for (final h in history) {
      if (h.status == s) return h.at;
    }
    return null;
  }

  factory Order.fromJson(Map<String, dynamic> j) {
    final buyer = j['buyer'];
    final amounts = j['amounts'] as Map<String, dynamic>? ?? {};
    final payment = j['payment'] as Map<String, dynamic>? ?? {};
    return Order(
      id: j['_id'],
      buyerId: _refId(buyer),
      buyerName: buyer is Map ? (buyer['name'] ?? '') : '',
      paymentMethod: j['paymentMethod'] ?? 'cod',
      paymentStatus: payment['status'] ?? 'pending',
      paymentId: payment['paymentId'],
      status: j['orderStatus'] ?? 'placed',
      items: (j['items'] as List? ?? []).map((i) => OrderItem.fromJson(i)).toList(),
      address: Address.fromJson(j['shippingAddress'] as Map<String, dynamic>? ?? {}),
      subtotal: _d(amounts['subtotal']),
      shipping: _d(amounts['shipping']),
      discount: _d(amounts['discount']),
      coupon: amounts['coupon'],
      gift: j['gift'] == true,
      giftNote: j['giftNote'],
      total: _d(amounts['total']),
      sellerTotal: j['sellerTotal'] == null ? null : _d(j['sellerTotal']),
      otherSellers: j['otherSellers'] == true,
      history: (j['statusHistory'] as List? ?? []).map((h) => StatusEvent(h['status'], _date(h['at']))).toList(),
      createdAt: _date(j['createdAt']),
    );
  }
}

class Review {
  final String id, userName, comment;
  final int rating;
  final DateTime createdAt;
  Review({required this.id, required this.userName, required this.comment, required this.rating, required this.createdAt});
  factory Review.fromJson(Map<String, dynamic> j) => Review(
    id: j['_id'],
    userName: j['user'] is Map ? (j['user']['name'] ?? 'Customer') : 'Customer',
    comment: j['comment'] ?? '',
    rating: _i(j['rating']),
    createdAt: _date(j['createdAt']),
  );
}

/// A DIY / ideas video (YouTube) picked by the admin, with the products it uses.
class DiyVideo {
  final String id, youtubeId, title, description;

  /// 'make' (make it yourself), 'reuse' (upcycle / give it a second life) or 'care' (use and look after it).
  final String kind;

  /// Lower-case materials, e.g. bamboo, clay, coconut.
  final List<String> tags;
  final Category? category;
  final List<Product> products;
  final bool active;
  final int sort;

  DiyVideo({
    required this.id,
    required this.youtubeId,
    required this.title,
    this.description = '',
    this.kind = 'make',
    this.tags = const [],
    this.category,
    this.products = const [],
    this.active = true,
    this.sort = 0,
  });

  static const kindLabels = {'make': 'Make it', 'reuse': 'Reuse', 'care': 'Care'};
  String get kindLabel => kindLabels[kind] ?? 'Make it';

  String get thumbnail => 'https://i.ytimg.com/vi/$youtubeId/hqdefault.jpg';
  String get watchUrl => 'https://www.youtube.com/watch?v=$youtubeId';

  factory DiyVideo.fromJson(Map<String, dynamic> j) {
    final c = j['category'];
    return DiyVideo(
      id: j['_id'],
      youtubeId: j['youtubeId'],
      title: j['title'] ?? '',
      description: j['description'] ?? '',
      kind: j['kind'] ?? 'make',
      tags: List<String>.from(j['tags'] ?? const []),
      category: c is Map<String, dynamic> ? Category.fromJson(c) : null,
      products: (j['products'] as List? ?? const []).map((p) => Product.fromJson(p)).toList(),
      active: j['active'] != false,
      sort: _i(j['sort']),
    );
  }

  /// The 11-character video id from any YouTube link (watch, youtu.be, shorts, embed) or a bare id.
  static String? parseYoutubeId(String input) {
    final s = input.trim();
    if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(s)) return s;
    final m = RegExp(r'(?:v=|youtu\.be/|/shorts/|/embed/|/live/)([A-Za-z0-9_-]{11})').firstMatch(s);
    return m?.group(1);
  }
}

/// The buyer's taste-quiz answers.
class Preferences {
  final List<String> categories; // category ids
  final List<String> materials; // lower-case, e.g. bamboo
  final double? budget; // null = no limit
  final DateTime? completedAt, skippedAt;
  const Preferences({this.categories = const [], this.materials = const [], this.budget, this.completedAt, this.skippedAt});

  bool get answered => completedAt != null;
  bool get settled => completedAt != null || skippedAt != null;

  factory Preferences.fromJson(Map<String, dynamic> j) => Preferences(
    categories: List<String>.from(j['categories'] ?? const []),
    materials: List<String>.from(j['materials'] ?? const []),
    budget: (j['budget'] as num?)?.toDouble(),
    completedAt: j['completedAt'] == null ? null : DateTime.parse(j['completedAt']),
    skippedAt: j['skippedAt'] == null ? null : DateTime.parse(j['skippedAt']),
  );
}

/// What the buyer has really bought (from orders that are paid or cash on delivery, not cancelled).
class EcoJourney {
  final int orders, items, plasticFree, biodegradable, locallyMade, recyclable, categoriesTried, categoriesTotal;
  final double? carbonKg;
  final DateTime? firstOrderAt, memberSince;
  const EcoJourney({
    this.orders = 0,
    this.items = 0,
    this.plasticFree = 0,
    this.biodegradable = 0,
    this.locallyMade = 0,
    this.recyclable = 0,
    this.categoriesTried = 0,
    this.categoriesTotal = 0,
    this.carbonKg,
    this.firstOrderAt,
    this.memberSince,
  });

  factory EcoJourney.fromJson(Map<String, dynamic> j) => EcoJourney(
    orders: _i(j['orders']),
    items: _i(j['items']),
    plasticFree: _i(j['plasticFree']),
    biodegradable: _i(j['biodegradable']),
    locallyMade: _i(j['locallyMade']),
    recyclable: _i(j['recyclable']),
    categoriesTried: _i(j['categoriesTried']),
    categoriesTotal: _i(j['categoriesTotal']),
    carbonKg: j['carbonKg'] == null ? null : _d(j['carbonKg']),
    firstOrderAt: j['firstOrderAt'] == null ? null : DateTime.parse(j['firstOrderAt']),
    memberSince: j['memberSince'] == null ? null : DateTime.parse(j['memberSince']),
  );
}

/// An inbox entry: a price drop, back-in-stock or restock reminder about one product.
class AppNotification {
  final int id;
  final String kind, title, body;
  final Product? product;
  final DateTime createdAt;
  final bool read;
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.product,
    required this.createdAt,
    required this.read,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
    id: _i(j['id']),
    kind: j['kind'] ?? '',
    title: j['title'] ?? '',
    body: j['body'] ?? '',
    product: j['product'] is Map<String, dynamic> ? Product.fromJson(j['product']) : null,
    createdAt: _date(j['createdAt']),
    read: j['read'] == true,
  );
}
