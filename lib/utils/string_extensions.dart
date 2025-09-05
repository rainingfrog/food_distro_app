extension StringCasingExtension on String {
  String capitalizeWords() =>
      split(' ').map((str) => str[0].toUpperCase() + str.substring(1)).join(' ');
}
