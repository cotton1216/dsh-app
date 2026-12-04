import 'package:dsh_app/remote/iam/ruyi_models_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ruyiModelsDiffer', () {
    test('同序同字段不算变化', () {
      expect(ruyiModelsDiffer(['a', 'b'], ['a', 'b']), isFalse);
    });

    test('新增、下线都算变化', () {
      expect(ruyiModelsDiffer(['a'], ['a', 'b']), isTrue);
      expect(ruyiModelsDiffer(['a', 'b'], ['a']), isTrue);
    });

    test('顺序变了也算变化：端点顺序就是推荐顺序', () {
      expect(ruyiModelsDiffer(['a', 'b'], ['b', 'a']), isTrue);
    });
  });
}
