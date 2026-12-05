# tok (row smoke `@tok.R`): Rust (extendr) with C (oniguruma) and C++
# (esaxx) that cc-rs compiled, linked by rzig (b15-stress ST2). tok's own
# trainer test, offline: a unigram model (trainer_unigram: esaxx's C++
# suffix array) and a wordpiece model (Rust only) trained from a two-line
# file; "bye bye" gives each of its ids twice. Then a tokenizer file that
# does not exist: the Rust Err comes back as an R error, not a crash.
f <- tempfile()
writeLines(c("hello world", "bye bye"), f)
models <- list(unigram = list(tok::model_unigram$new(), tok::trainer_unigram$new()),
               wordpiece = list(tok::model_wordpiece$new(), tok::trainer_wordpiece$new()))
ok <- vapply(models, function(m) {
  t <- tok::tokenizer$new(m[[1]])
  t$pre_tokenizer <- tok::pre_tokenizer_whitespace$new()
  t$train(f, m[[2]])
  ids <- t$encode("bye bye")$ids
  is.integer(ids) && length(ids) > 0 && all(table(ids) == 2)
}, NA)
err <- tryCatch({
  tok::tokenizer$from_file(tempfile(fileext = ".json"))
  "no error"
}, error = function(e) conditionMessage(e))
print(list(trained = ok, error = err))
all(ok) && err != "no error"
