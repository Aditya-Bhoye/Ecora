import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'core/theme.dart';
import 'router.dart';
import 'state/auth_provider.dart';
import 'state/cart_provider.dart';
import 'state/compare_provider.dart';
import 'state/location_provider.dart';
import 'state/notifications_provider.dart';
import 'state/personalization_provider.dart';
import 'state/recently_viewed_provider.dart';
import 'state/wishlist_provider.dart';
import 'widgets/brand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
  final location = LocationProvider();
  await location.init();
  final auth = AuthProvider()..init();
  runApp(EcoraApp(auth: auth, location: location));
}

class EcoraApp extends StatefulWidget {
  final AuthProvider auth;
  final LocationProvider location;
  const EcoraApp({super.key, required this.auth, required this.location});

  @override
  State<EcoraApp> createState() => _EcoraAppState();
}

class _EcoraAppState extends State<EcoraApp> {
  late final GoRouter _router = createRouter(widget.auth, widget.location);

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.auth),
        ChangeNotifierProvider.value(value: widget.location),
        ChangeNotifierProvider(create: (_) => RecentlyViewedProvider()),
        ChangeNotifierProvider(create: (_) => CompareProvider()),
        ChangeNotifierProxyProvider<AuthProvider, CartProvider>(
          create: (_) => CartProvider(),
          update: (_, auth, cart) => (cart ?? CartProvider())..updateAuth(auth),
        ),
        ChangeNotifierProxyProvider<AuthProvider, WishlistProvider>(
          create: (_) => WishlistProvider(),
          update: (_, auth, wishlist) => (wishlist ?? WishlistProvider())..updateAuth(auth),
        ),
        ChangeNotifierProxyProvider<AuthProvider, NotificationsProvider>(
          create: (_) => NotificationsProvider(),
          update: (_, auth, n) => (n ?? NotificationsProvider())..updateAuth(auth),
        ),
        ChangeNotifierProxyProvider2<CartProvider, WishlistProvider, PersonalizationProvider>(
          create: (_) => PersonalizationProvider(),
          update: (_, cart, wishlist, p) => (p ?? PersonalizationProvider())..update(cart, wishlist),
        ),
      ],
      child: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          if (auth.loading) {
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              home: const Scaffold(
                backgroundColor: Colors.white,
                body: Center(child: EcoraLogo(size: 140)),
              ),
            );
          }
          return MaterialApp.router(
            title: 'Ecora',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(),
            scrollBehavior: const SmoothScrollBehavior(),
            routerConfig: _router,
          );
        },
      ),
    );
  }
}
