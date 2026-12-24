# Проверка Shoes v0.3.8

Скачать shoes-aarch64-unknown-linux-musl.tar.gz и SHA256SUMS из [релиза](https://github.com/cfal/shoes/releases/tag/v0.3.8). Запустить на ПК из корня проекта:

```sh
python3 shoes/verify.py shoes-aarch64-unknown-linux-musl.tar.gz
```

Контрольная сумма архива совпала с SHA256SUMS. ELF64 little-endian AArch64, 28 310 216 байт, без PT_INTERP. SHA‑256 файла shoes — 3b5a6c7c6a89dded7b4aed52d0f4250615ff5a6f233e397c890fab617f877b42. Внешний загрузчик glibc не требуется. Пригодность системных вызовов, размер страниц и доступную память проверяем на роутере. Тест в GitHub Actions запускает ядро на Ubuntu ARM64.

[Лицензия Shoes](https://github.com/cfal/shoes/blob/v0.3.8/LICENSE) — MIT. Архив содержит LICENSE, THIRD_PARTY_NOTICES.md и licenses/. При распространении сохранять комплект целиком, включая сведения о Rust, musl, Go и AnyTLS. Для GotaTun под MPL 2.0 обеспечить доступ к соответствующим исходникам ревизии c541472b40ec489ba7bdfd048512e89e556c7a3c согласно [уведомлениям](https://github.com/cfal/shoes/blob/v0.3.8/THIRD_PARTY_NOTICES.md). Здесь бинарники не распространяются. Перед выпуском провести поимённую проверку зависимостей итоговой сборки.
