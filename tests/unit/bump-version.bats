#!/usr/bin/env bats

setup() {
  TESTS_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ROOT_DIR="$(cd "$TESTS_DIR/.." && pwd)"
  BUMP_SCRIPT="$ROOT_DIR/scripts/shared/bump-version.sh"

  TEST_TMPDIR="$(mktemp -d)"
  cd "$TEST_TMPDIR"
}

teardown() {
  rm -rf "$TEST_TMPDIR"
}

@test "bump-version: atualiza package.json e package-lock.json preservando indentacao" {
  cat > package.json <<'EOF'
{
  "name": "my-app",
  "version": "1.0.0",
  "dependencies": {
    "lodash": "4.17.21"
  }
}
EOF

  cat > package-lock.json <<'EOF'
{
  "name": "my-app",
  "version": "1.0.0",
  "lockfileVersion": 3,
  "packages": {
    "": {
      "name": "my-app",
      "version": "1.0.0"
    },
    "node_modules/lodash": {
      "version": "4.17.21"
    }
  }
}
EOF

  run bash "$BUMP_SCRIPT" --version "v1.2.3" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "package.json"
  echo "$output" | grep -Fx "package-lock.json"

  grep -F '"version": "1.2.3"' package.json
  grep -F '"lodash": "4.17.21"' package.json
  grep -F '"version": "4.17.21"' package-lock.json
  [ "$(grep -c '"version": "1.2.3"' package-lock.json)" -eq 2 ]
}

@test "bump-version: atualiza composer.json existente e insere version quando ausente" {
  cat > composer.json <<'EOF'
{
    "name": "vendor/pkg",
    "description": "Demo package",
    "version": "0.1.0",
    "require": {
        "php": "^8.2"
    }
}
EOF

  run bash "$BUMP_SCRIPT" --version "2.0.0-rc.1" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "composer.json"
  grep -F '"version": "2.0.0-rc.1"' composer.json

  # Test insertion when version is missing
  cat > composer.json <<'EOF'
{
    "name": "vendor/pkg",
    "description": "No version yet"
}
EOF

  run bash "$BUMP_SCRIPT" --version "v1.0.0" --project-path "."
  [ "$status" -eq 0 ]
  grep -F '"version": "1.0.0"' composer.json
}

@test "bump-version: atualiza pyproject.toml apenas em [project] e [tool.poetry]" {
  cat > pyproject.toml <<'EOF'
[project]
name = "demo-py"
version = "0.2.0"

[project.dependencies]
version = "9.9.9"

[tool.poetry]
name = "demo-py"
version = '0.2.0'

[tool.poetry.dependencies]
python = "^3.11"
EOF

  run bash "$BUMP_SCRIPT" --version "v1.5.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "pyproject.toml"
  grep -F 'version = "1.5.0"' pyproject.toml
  grep -F "version = '1.5.0'" pyproject.toml
  grep -F 'version = "9.9.9"' pyproject.toml
}

@test "bump-version: atualiza project.toml" {
  cat > project.toml <<'EOF'
[project]
id = "example"
version = "0.3.0"
EOF

  run bash "$BUMP_SCRIPT" --version "v0.4.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "project.toml"
  grep -F 'version = "0.4.0"' project.toml
}

@test "bump-version: atualiza Cargo.toml apenas em [package]" {
  cat > Cargo.toml <<'EOF'
[package]
name = "demo-rs"
version = "0.1.0"

[dependencies]
serde = { version = "1.0.0" }
EOF

  run bash "$BUMP_SCRIPT" --version "1.1.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "Cargo.toml"
  grep -F 'version = "1.1.0"' Cargo.toml
  grep -F 'serde = { version = "1.0.0" }' Cargo.toml
}

@test "bump-version: atualiza pubspec.yaml preservando sufixo +build" {
  cat > pubspec.yaml <<'EOF'
name: demo_flutter
version: 1.0.0+42
EOF

  run bash "$BUMP_SCRIPT" --version "v1.2.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "pubspec.yaml"
  grep -F "version: 1.2.0+42" pubspec.yaml

  # Sem sufixo +build
  cat > pubspec.yaml <<'EOF'
name: demo_flutter
version: 1.0.0
EOF

  run bash "$BUMP_SCRIPT" --version "v1.2.0" --project-path "."
  [ "$status" -eq 0 ]
  grep -F "version: 1.2.0" pubspec.yaml
}

@test "bump-version: atualiza *.csproj (<Version> e <PackageVersion>)" {
  cat > MyApp.csproj <<'EOF'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Version>1.0.0</Version>
    <PackageVersion>1.0.0</PackageVersion>
  </PropertyGroup>
</Project>
EOF

  run bash "$BUMP_SCRIPT" --version "v2.1.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "MyApp.csproj"
  grep -F "<Version>2.1.0</Version>" MyApp.csproj
  grep -F "<PackageVersion>2.1.0</PackageVersion>" MyApp.csproj
}

@test "bump-version: atualiza pom.xml sem tocar em parent ou dependencies" {
  cat > pom.xml <<'EOF'
<project>
  <parent>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-parent</artifactId>
    <version>3.2.0</version>
  </parent>
  <artifactId>demo</artifactId>
  <version>1.0.0</version>
  <dependencies>
    <dependency>
      <groupId>junit</groupId>
      <artifactId>junit</artifactId>
      <version>4.13.2</version>
    </dependency>
  </dependencies>
</project>
EOF

  run bash "$BUMP_SCRIPT" --version "v1.3.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "pom.xml"
  grep -F "<version>1.3.0</version>" pom.xml
  grep -F "<version>3.2.0</version>" pom.xml
  grep -F "<version>4.13.2</version>" pom.xml
}

@test "bump-version: atualiza build.gradle e build.gradle.kts" {
  cat > build.gradle <<'EOF'
version '0.1.0'
dependencies {
    implementation 'com.example:lib:1.0.0'
}
EOF

  cat > build.gradle.kts <<'EOF'
version = "0.1.0"
EOF

  run bash "$BUMP_SCRIPT" --version "v2.0.0" --project-path "."
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "build.gradle"
  echo "$output" | grep -Fx "build.gradle.kts"
  grep -F "version '2.0.0'" build.gradle
  grep -F 'version = "2.0.0"' build.gradle.kts
}

@test "bump-version: atualiza VERSION e arquivos explicitos via --version-files" {
  echo "0.0.1" > VERSION
  echo "0.0.1" > version.txt

  run bash "$BUMP_SCRIPT" --version "v2.3.4-rc.1" --project-path "." --version-files "VERSION,version.txt"
  [ "$status" -eq 0 ]
  echo "$output" | grep -Fx "VERSION"
  echo "$output" | grep -Fx "version.txt"
  [ "$(cat VERSION)" = "2.3.4-rc.1" ]
  [ "$(cat version.txt)" = "2.3.4-rc.1" ]
}

@test "bump-version: nao auto-detecta version.txt" {
  printf "v1.0.0\npatch\n" > version.txt
  run bash "$BUMP_SCRIPT" --version "v1.0.1" --project-path "."
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -Fx "version.txt"
  grep -F "patch" version.txt
}
