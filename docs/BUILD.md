# Сборка ARM64

На Linux ARM64 с Rust 1.89+ из корня проекта выполните

    rustup target add aarch64-unknown-linux-musl
    cargo build --manifest-path daemon/Cargo.toml --release --target aarch64-unknown-linux-musl

Результат в daemon/target/aarch64-unknown-linux-musl/release/shoes-keenetic. Внешних зависимостей Cargo нет. Воспроизводимый сценарий размещения файлов во временном префиксе и тестирования с проверенным ядром приведён в [.github/workflows/daemon.yml](../.github/workflows/daemon.yml). Не запускайте scripts/test-daemon.sh с рабочим префиксом, он меняет порт и завершает службу.
