import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A reverse-geocoded place, used for the "Delivering to" header and address autofill.
class Place {
  final String street, area, city, state, pincode;
  const Place({this.street = '', this.area = '', this.city = '', this.state = '', this.pincode = ''});

  /// "Bengaluru, Karnataka"
  String get label => [city, state].where((s) => s.isNotEmpty).join(', ');
}

enum LocationStatus { unknown, granted, denied, deniedForever, serviceOff, failed }

/// Asks for location once on first launch and remembers the last known place.
class LocationProvider extends ChangeNotifier {
  static const _askedKey = 'location_asked';
  static const _placeKey = 'location_place';

  late SharedPreferences _prefs;
  bool askedOnce = false;
  bool busy = false;
  Place? place;
  LocationStatus status = LocationStatus.unknown;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    askedOnce = _prefs.getBool(_askedKey) ?? false;
    final saved = _prefs.getStringList(_placeKey);
    if (saved != null && saved.length == 5) {
      place = Place(street: saved[0], area: saved[1], city: saved[2], state: saved[3], pincode: saved[4]);
    }
    // Refresh quietly in the background if permission was granted before
    if (askedOnce) {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
        request().catchError((_) => null);
      }
    }
  }

  /// Marks the first-launch prompt as done without asking (user tapped "Not now").
  Future<void> skip() async {
    askedOnce = true;
    await _prefs.setBool(_askedKey, true);
    notifyListeners();
  }

  /// Requests permission if needed, then looks up the current place. Returns it, or null on failure.
  /// [live] skips the phone's cached position and waits for a fresh, accurate fix (the user asked for it).
  Future<Place?> request({bool live = false}) async {
    busy = true;
    notifyListeners();
    try {
      if (!askedOnce) {
        askedOnce = true;
        await _prefs.setBool(_askedKey, true);
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        status = LocationStatus.serviceOff;
        return null;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.deniedForever) {
        status = LocationStatus.deniedForever;
        return null;
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) {
        status = LocationStatus.denied;
        return null;
      }

      final pos =
          (live ? null : await Geolocator.getLastKnownPosition()) ??
          await Geolocator.getCurrentPosition(
            locationSettings: LocationSettings(accuracy: live ? LocationAccuracy.high : LocationAccuracy.medium, timeLimit: const Duration(seconds: 15)),
          );
      final marks = await Geocoding().placemarkFromCoordinates(pos.latitude, pos.longitude);
      if (marks.isEmpty) {
        status = LocationStatus.failed;
        return null;
      }
      final m = marks.first;
      place = Place(
        street: [m.subThoroughfare, m.thoroughfare].where((s) => s != null && s.isNotEmpty).join(' '),
        area: m.subLocality ?? '',
        city: (m.locality?.isNotEmpty ?? false) ? m.locality! : (m.subAdministrativeArea ?? ''),
        state: m.administrativeArea ?? '',
        pincode: m.postalCode ?? '',
      );
      status = LocationStatus.granted;
      await _prefs.setStringList(_placeKey, [place!.street, place!.area, place!.city, place!.state, place!.pincode]);
      return place;
    } catch (_) {
      status = LocationStatus.failed;
      return null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// When the user blocked the permission, only the system settings page can re-enable it.
  Future<void> openSettings() => status == LocationStatus.serviceOff ? Geolocator.openLocationSettings() : Geolocator.openAppSettings();
}
