import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/period.dart';

/// Starts the week on the day that is usual in the country set on the phone.
///
/// Everybit speaks only English, and Material's English week always starts on
/// a Sunday. With this, `MaterialLocalizations.firstDayOfWeekIndex` is right
/// for every calendar in the app.
class PhoneWeek extends LocalizationsDelegate<MaterialLocalizations> {
  const PhoneWeek(this.country);
  final String? country;

  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(_Localizations(firstWeekdayIn(country)));
  @override
  bool shouldReload(PhoneWeek old) => old.country != country;
}

class _Localizations extends DefaultMaterialLocalizations {
  const _Localizations(this.firstDayOfWeekIndex);
  @override
  final int firstDayOfWeekIndex;
}
