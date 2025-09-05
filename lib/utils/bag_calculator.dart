Map<String, int> calculateBags(int adults, int kids) {
  int brown = 1;
  int white = 1;

  if (adults >= 4) {
    brown += 1;
    if (kids >= 4) {
      white += 2;
    } else if (kids > 0) {
      white += 1;
    }
  } else {
    if (kids >= 4) {
      white += 1;
    }
  }

  return {'brown': brown, 'white': white};
}
