class AppStrings {
  AppStrings._();
  static String lang = 'vi';
  static bool get isEn => lang == 'en';
}

String tr(String vi, String en) => AppStrings.lang == 'en' ? en : vi;
