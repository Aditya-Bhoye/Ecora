// App configuration. These values are public by design (they ship inside every copy of the app);
// secrets (Supabase secret key, Cashfree, Gmail) live only in Supabase Edge Function secrets.
// The app talks to Supabase directly (database functions, Storage, Edge Functions); there is no separate server.
// Any value can be overridden at build time, e.g. `flutter run --dart-define=SUPABASE_URL=...`.

/// Supabase -> Project Settings -> API Keys (project URL and publishable key).
const String supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://rkbhtyylxhflgasyctah.supabase.co');
const String supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: 'sb_publishable_C2UL9hMMGM5BghOA3GOZKA_UUzgpm3l');

/// Google Cloud Console -> Credentials -> the *Web application* OAuth client ID (not the Android one).
const String googleWebClientId = String.fromEnvironment(
  'GOOGLE_WEB_CLIENT_ID',
  defaultValue: '197834735164-b9pi133ctai77i6t2vdnlevda7oa3kgb.apps.googleusercontent.com',
);

const double freeShippingAbove = 499;
const double shippingFee = 40;
