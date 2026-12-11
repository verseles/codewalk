import 'package:codewalk/shared/rendering/file_type_icon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:simple_icons/simple_icons.dart';

void main() {
  group('fileTypeIcon', () {
    test('a known extension gives its logo', () {
      expect(fileTypeIcon('lib/main.dart'), SimpleIcons.dart);
      expect(fileTypeIcon('src/app.ts'), SimpleIcons.typescript);
      expect(fileTypeIcon('src/view.tsx'), SimpleIcons.react);
      expect(fileTypeIcon('tool/run.py'), SimpleIcons.python);
      expect(fileTypeIcon('README.md'), SimpleIcons.markdown);
      expect(fileTypeIcon('config.yml'), SimpleIcons.yaml);
    });

    test('a known file name wins over its extension', () {
      expect(fileTypeIcon('package.json'), SimpleIcons.npm);
      expect(fileTypeIcon('app/pubspec.yaml'), SimpleIcons.dart);
      expect(fileTypeIcon('Dockerfile'), SimpleIcons.docker);
      expect(fileTypeIcon('.gitignore'), SimpleIcons.git);
      expect(fileTypeIcon('Cargo.toml'), SimpleIcons.rust);
      expect(fileTypeIcon('vite.config.ts'), SimpleIcons.vite);
      expect(fileTypeIcon('.env.local'), SimpleIcons.dotenv);
      expect(
        fileTypeIcon('.github/workflows/ci.yml'),
        SimpleIcons.githubactions,
      );
    });

    test('generic kinds use a Material Symbol', () {
      expect(fileTypeIcon('assets/logo.PNG'), Symbols.image);
      expect(fileTypeIcon('docs/spec.pdf'), Symbols.picture_as_pdf);
      expect(fileTypeIcon('dist/app.tar.gz'), Symbols.folder_zip);
    });

    test('case and separators do not matter', () {
      expect(fileTypeIcon('LIB/MAIN.DART'), SimpleIcons.dart);
      expect(fileTypeIcon(r'src\Program.cs'), SimpleIcons.dotnet);
      expect(fileTypeIcon(r'C:\app\package.json'), SimpleIcons.npm);
    });

    test('an unknown type, a folder or no name gives null', () {
      expect(fileTypeIcon('notes.txt'), isNull);
      expect(fileTypeIcon('LICENSE'), isNull);
      expect(fileTypeIcon('data.unknownext'), isNull);
      expect(fileTypeIcon('trailing.'), isNull);
      expect(fileTypeIcon('lib/'), isNull);
      expect(fileTypeIcon(''), isNull);
    });
  });
}
