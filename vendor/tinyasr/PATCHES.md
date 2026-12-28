# Mynah's patches to the vendored tinyasr

`VENDORED_COMMIT` is the upstream commit (dkaraush/tinyasr) this copy was taken from. These changes are Mynah's own
and live only here (nothing is sent upstream). When re-vendoring, apply each again and run
`cargo test --features c-api --manifest-path vendor/tinyasr/Cargo.toml`.

## 1. Word confidence, `"conf"` (Mynah 0.8.5)

Every word in the JSON of `tinyasr_session_push` / `tinyasr_session_finish` events and of `tinyasr_file_next` gets
`"conf": 0..1` after `"end"`: how sure the recognizer was of the word. Readers that do not know the key ignore it.

- `src/model.rs`: `Token.nb`, the token's log-probability **among the non-blank outputs**, `log p(token) -
  log(1 - p(blank))` (`lse_except`), recorded by all four decoders (greedy and beam, RNN-T and TDT) next to `logp`,
  which stays as it was (it picks the language). Why not `logp`: a TDT model spreads an emission over neighbouring
  frames, so blank takes most of a frame's mass even for a token it is sure of; measured on 235 synthetic phrases
  (Mynah 0.8.5 report), the plain `logp` barely tells misheard words apart (AUC 0.68), the non-blank one does (0.91).
- `src/text.rs`: `W` keeps `lps`, the `nb` of the word's tokens with a letter or digit (of all of them for a word of
  punctuation only); `W::conf()` is the probability of the least sure one (`exp(min)`; the mean was measured too and
  is no better). Units cut out of a word (Khmer, Chinese) share the word's.
- `src/lib.rs`: `Word.conf`; `src/file.rs`, `src/session.rs`: filled from `W::conf()`; `src/tinypar.rs`: 1 for
  line-break words.
- `src/ffi.rs`: `words()` writes `"conf":{:.2}`; `include/tinyasr.h`: documented.
- Tests: `model::tests::non_blank_confidence`, `text::tests::word_confidence`, `ffi::tests::words_json_has_confidence`.
