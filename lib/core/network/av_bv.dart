const _xorCode = 23442827791579;
const _base = 58;
const _alphabet = 'FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf';

/// AV 号转 BV 号工具。
///
/// 公开算法常量与映射表来自 B 站前端常见的 `av2bv` 实现；
/// 见 https://www.bilibili.com/blackboard/topic-list.html 及社区 wiki。
String av2bv(int aid) {
  final bytes = <String>[
    'B',
    'V',
    '1',
    '0',
    '0',
    '0',
    '0',
    '0',
    '0',
    '0',
    '0',
    '0',
  ];
  var bvIndex = bytes.length - 1;

  BigInt tmp = (BigInt.one << 51) | BigInt.from(aid);
  tmp = tmp ^ BigInt.from(_xorCode);

  while (tmp > BigInt.zero) {
    final remainder = tmp % BigInt.from(_base);
    bytes[bvIndex] = _alphabet[remainder.toInt()];
    tmp = tmp ~/ BigInt.from(_base);
    bvIndex--;
  }

  _swap(bytes, 3, 9);
  _swap(bytes, 4, 7);

  return bytes.join();
}

/// 由标准 BV 号还原评论接口使用的稿件数字编号。
int? bv2av(String bvid) {
  if (bvid.length != 12 || !bvid.startsWith('BV1')) return null;
  final chars = bvid.split('');
  _swap(chars, 3, 9);
  _swap(chars, 4, 7);

  var value = BigInt.zero;
  for (final char in chars.skip(3)) {
    final digit = _alphabet.indexOf(char);
    if (digit < 0) return null;
    value = value * BigInt.from(_base) + BigInt.from(digit);
  }

  final mask = (BigInt.one << 51) - BigInt.one;
  final aid = ((value & mask) ^ BigInt.from(_xorCode)).toInt();
  return aid > 0 && av2bv(aid) == bvid ? aid : null;
}

void _swap(List<String> list, int i, int j) {
  final temp = list[i];
  list[i] = list[j];
  list[j] = temp;
}
