import 'package:flutter/widgets.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:simple_icons/simple_icons.dart';

/// The icon of a file's type (#586, #592): a monochrome logo of the language,
/// tool or format when one is known, a Material Symbol for a generic kind
/// (image, archive, audio...), or null, so the caller keeps its own generic
/// icon. A known file name wins over its extension. Both `/` and `\` separate
/// names. Every icon is a constant, so the icon fonts stay tree-shaken
/// (ADR-012).
IconData? fileTypeIcon(String path) {
  final value = path.replaceAll(r'\', '/').toLowerCase();
  if (value.endsWith('/')) return null;
  final name = value.split('/').last;
  if (name.isEmpty) return null;
  if (value.contains('.github/workflows/') &&
      (name.endsWith('.yml') || name.endsWith('.yaml'))) {
    return SimpleIcons.githubactions;
  }
  if (_byName(name) case final icon?) return icon;
  for (final (prefix, icon) in _namePrefixes) {
    if (name.startsWith(prefix)) return icon;
  }
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return _byExtension(name.substring(dot + 1));
}

IconData? _byName(String name) => switch (name) {
  'package.json' || 'package-lock.json' || '.npmrc' => SimpleIcons.npm,
  'yarn.lock' || '.yarnrc' || '.yarnrc.yml' => SimpleIcons.yarn,
  'pnpm-lock.yaml' || 'pnpm-workspace.yaml' => SimpleIcons.pnpm,
  'bun.lock' || 'bun.lockb' || 'bunfig.toml' => SimpleIcons.bun,
  'deno.json' || 'deno.jsonc' || 'deno.lock' => SimpleIcons.deno,
  '.nvmrc' || '.node-version' => SimpleIcons.nodedotjs,
  'tsconfig.json' => SimpleIcons.typescript,
  'pubspec.yaml' ||
  'pubspec.lock' ||
  'analysis_options.yaml' => SimpleIcons.dart,
  'dockerfile' ||
  'containerfile' ||
  '.dockerignore' ||
  'compose.yml' ||
  'compose.yaml' => SimpleIcons.docker,
  '.gitignore' ||
  '.gitattributes' ||
  '.gitmodules' ||
  '.gitkeep' => SimpleIcons.git,
  '.gitlab-ci.yml' => SimpleIcons.gitlab,
  'makefile' || 'gnumakefile' => SimpleIcons.gnu,
  'cmakelists.txt' => SimpleIcons.cmake,
  'cargo.toml' || 'cargo.lock' => SimpleIcons.rust,
  'go.mod' || 'go.sum' || 'go.work' => SimpleIcons.go,
  'gemfile' || 'gemfile.lock' || 'rakefile' => SimpleIcons.ruby,
  'requirements.txt' ||
  'pyproject.toml' ||
  'pipfile' ||
  'pipfile.lock' ||
  'setup.py' ||
  'setup.cfg' ||
  'poetry.lock' ||
  'uv.lock' => SimpleIcons.python,
  'build.gradle' ||
  'build.gradle.kts' ||
  'settings.gradle' ||
  'settings.gradle.kts' ||
  'gradle.properties' ||
  'gradlew' => SimpleIcons.gradle,
  'androidmanifest.xml' => SimpleIcons.android,
  '.env' => SimpleIcons.dotenv,
  '.editorconfig' => SimpleIcons.editorconfig,
  'turbo.json' => SimpleIcons.turborepo,
  'firebase.json' || '.firebaserc' => SimpleIcons.firebase,
  'vercel.json' => SimpleIcons.vercel,
  'netlify.toml' => SimpleIcons.netlify,
  'renovate.json' => SimpleIcons.renovate,
  'biome.json' || 'biome.jsonc' => SimpleIcons.biome,
  'flake.nix' || 'flake.lock' => SimpleIcons.nixos,
  'nginx.conf' => SimpleIcons.nginx,
  '.bashrc' || '.bash_profile' || '.zshrc' || '.profile' => SimpleIcons.gnubash,
  _ => null,
};

/// Tool configs named by a prefix, whatever their extension.
const _namePrefixes = <(String, IconData)>[
  ('.env.', SimpleIcons.dotenv),
  ('dockerfile.', SimpleIcons.docker),
  ('docker-compose.', SimpleIcons.docker),
  ('tsconfig.', SimpleIcons.typescript),
  ('vite.config.', SimpleIcons.vite),
  ('vitest.config.', SimpleIcons.vitest),
  ('eslint.config.', SimpleIcons.eslint),
  ('.eslintrc', SimpleIcons.eslint),
  ('prettier.config.', SimpleIcons.prettier),
  ('.prettierrc', SimpleIcons.prettier),
  ('stylelint.config.', SimpleIcons.stylelint),
  ('.stylelintrc', SimpleIcons.stylelint),
  ('tailwind.config.', SimpleIcons.tailwindcss),
  ('next.config.', SimpleIcons.nextdotjs),
  ('nuxt.config.', SimpleIcons.nuxt),
  ('svelte.config.', SimpleIcons.svelte),
  ('astro.config.', SimpleIcons.astro),
  ('jest.config.', SimpleIcons.jest),
  ('webpack.config.', SimpleIcons.webpack),
  ('babel.config.', SimpleIcons.babel),
  ('.babelrc', SimpleIcons.babel),
];

IconData? _byExtension(String extension) => switch (extension) {
  'dart' => SimpleIcons.dart,
  'ts' || 'mts' || 'cts' => SimpleIcons.typescript,
  'tsx' || 'jsx' => SimpleIcons.react,
  'js' || 'mjs' || 'cjs' => SimpleIcons.javascript,
  'py' || 'pyi' || 'pyw' => SimpleIcons.python,
  'ipynb' => SimpleIcons.jupyter,
  'go' => SimpleIcons.go,
  'rs' => SimpleIcons.rust,
  'kt' || 'kts' => SimpleIcons.kotlin,
  'java' => SimpleIcons.openjdk,
  'groovy' => SimpleIcons.apachegroovy,
  'gradle' => SimpleIcons.gradle,
  'swift' => SimpleIcons.swift,
  'c' || 'h' => SimpleIcons.c,
  'cpp' || 'cc' || 'cxx' || 'hpp' || 'hh' || 'hxx' => SimpleIcons.cplusplus,
  'cs' || 'fs' || 'csproj' || 'sln' => SimpleIcons.dotnet,
  'rb' || 'gemspec' => SimpleIcons.ruby,
  'php' => SimpleIcons.php,
  'lua' => SimpleIcons.lua,
  'scala' || 'sc' => SimpleIcons.scala,
  'ex' || 'exs' => SimpleIcons.elixir,
  'erl' || 'hrl' => SimpleIcons.erlang,
  'hs' => SimpleIcons.haskell,
  'clj' || 'cljs' || 'edn' => SimpleIcons.clojure,
  'r' => SimpleIcons.r,
  'jl' => SimpleIcons.julia,
  'zig' => SimpleIcons.zig,
  'nim' => SimpleIcons.nim,
  'vue' => SimpleIcons.vuedotjs,
  'svelte' => SimpleIcons.svelte,
  'astro' => SimpleIcons.astro,
  'html' || 'htm' => SimpleIcons.html5,
  'css' => SimpleIcons.css,
  'scss' || 'sass' => SimpleIcons.sass,
  'less' => SimpleIcons.less,
  'md' || 'markdown' => SimpleIcons.markdown,
  'mdx' => SimpleIcons.mdx,
  'json' || 'jsonc' || 'json5' => SimpleIcons.json,
  'yaml' || 'yml' => SimpleIcons.yaml,
  'toml' => SimpleIcons.toml,
  'xml' || 'plist' || 'xsd' => SimpleIcons.xml,
  'db' || 'sqlite' || 'sqlite3' => SimpleIcons.sqlite,
  'sh' || 'bash' || 'zsh' || 'fish' => SimpleIcons.gnubash,
  'graphql' || 'gql' => SimpleIcons.graphql,
  'tf' || 'tfvars' => SimpleIcons.terraform,
  'nix' => SimpleIcons.nixos,
  'svg' => SimpleIcons.svg,
  'sql' => Symbols.database,
  'ps1' || 'bat' || 'cmd' => Symbols.terminal,
  'png' ||
  'jpg' ||
  'jpeg' ||
  'gif' ||
  'webp' ||
  'bmp' ||
  'ico' ||
  'avif' ||
  'heic' => Symbols.image,
  'pdf' => Symbols.picture_as_pdf,
  'zip' ||
  'tar' ||
  'gz' ||
  'tgz' ||
  'bz2' ||
  'xz' ||
  '7z' ||
  'rar' ||
  'jar' => Symbols.folder_zip,
  'mp3' ||
  'wav' ||
  'ogg' ||
  'flac' ||
  'm4a' ||
  'aac' ||
  'opus' => Symbols.audio_file,
  'mp4' || 'mov' || 'webm' || 'mkv' || 'avi' => Symbols.video_file,
  'csv' || 'tsv' || 'xls' || 'xlsx' => Symbols.table,
  'lock' => Symbols.lock,
  'ttf' || 'otf' || 'woff' || 'woff2' => Symbols.font_download,
  _ => null,
};
