import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/remote/iam/ruyi_models_sync.dart';
import 'package:flutter_test/flutter_test.dart';

ProviderModelSpec spec(String id, {String? name, int? contextWindow, int? maxTokens, List<String>? input}) => ProviderModelSpec(
  id: id,
  name: name,
  contextWindow: contextWindow,
  maxTokens: maxTokens,
  input: input,
);

void main() {
  group('ruyiModelsDiffer', () {
    test('同序同字段不算变化', () {
      final a = [spec('a', name: 'A'), spec('b', name: 'B')];
      final b = [spec('a', name: 'A'), spec('b', name: 'B')];
      expect(ruyiModelsDiffer(a, b), isFalse);
    });

    test('新增、下线都算变化', () {
      expect(ruyiModelsDiffer([spec('a')], [spec('a'), spec('b')]), isTrue);
      expect(ruyiModelsDiffer([spec('a'), spec('b')], [spec('a')]), isTrue);
    });

    test('顺序变了也算变化：端点顺序就是推荐顺序', () {
      expect(ruyiModelsDiffer([spec('a'), spec('b')], [spec('b'), spec('a')]), isTrue);
    });

    test('元数据变化算变化', () {
      expect(ruyiModelsDiffer([spec('a', name: 'A')], [spec('a', name: 'A2')]), isTrue);
      expect(ruyiModelsDiffer([spec('a', contextWindow: 8)], [spec('a', contextWindow: 16)]), isTrue);
      expect(ruyiModelsDiffer([spec('a', maxTokens: 1)], [spec('a', maxTokens: 2)]), isTrue);
      expect(ruyiModelsDiffer([spec('a', input: ['text'])], [spec('a', input: ['text', 'image'])]), isTrue);
    });
  });
}
