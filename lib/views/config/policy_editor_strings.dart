import 'package:material_ui/material_ui.dart';

String policyText(BuildContext context, String chinese, String english) =>
    Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;
