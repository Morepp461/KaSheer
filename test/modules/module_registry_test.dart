import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/modules/module_registry.dart';

void main() {
  group('ModuleRegistry', () {
    test('every template references registered modules', () {
      final ids = ModuleRegistry.modules.map((module) => module.id).toSet();
      for (final template in ModuleRegistry.templates) {
        expect(template.defaultModules.toSet().difference(ids), isEmpty, reason: template.code);
      }
    });

    test('every module dependency is registered', () {
      final ids = ModuleRegistry.modules.map((module) => module.id).toSet();
      for (final module in ModuleRegistry.modules) {
        expect(module.dependencies.toSet().difference(ids), isEmpty, reason: module.id);
      }
    });

    test('unknown industries fall back to generic template', () {
      expect(ModuleRegistry.templateFor('unknown').code, 'generic');
    });
  });
}
