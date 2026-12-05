# gifski (row smoke `@gifski.R`): Rust code linked by rzig (b15-stress ST2):
# on linux and macOS cargo's static library, on Windows the r-windows
# bundle's prebuilt one (FORCE_STATIC_GIFSKI=1), whose C link needs zig's
# libunwind (windows.zig's unwinder). Two 2x2 PNG frames, constants (no
# graphics device, no network), encoded by gifski's Rust encoder (its
# threads); the file must start with "GIF". Then a frame that is no PNG:
# the encoder's error comes back as an R error, not a crash.
hex <- c(red = "89504e470d0a1a0a0000000d4948445200000002000000020802000000fdd49a73000000104944415478da63f8cfc000440c100a001fee03fd635ebb5b0000000049454e44ae426082",
         blue = "89504e470d0a1a0a0000000d4948445200000002000000020802000000fdd49a730000000f4944415478da636060f80f46600a0017f603fdc7908bb40000000049454e44ae426082")
png <- vapply(names(hex), function(n) {
  f <- tempfile(n, fileext = ".png")
  x <- hex[[n]]
  writeBin(as.raw(strtoi(substring(x, seq(1, nchar(x), 2), seq(2, nchar(x), 2)), 16L)), f)
  f
}, "")
gif <- tempfile(fileext = ".gif")
gifski::gifski(png, gif, width = 2, height = 2, delay = 0.5, progress = FALSE)
ok <- identical(readBin(gif, "raw", 3), charToRaw("GIF"))
bad <- tempfile(fileext = ".png")
writeLines("not a png", bad)
err <- tryCatch({
  gifski::gifski(bad, tempfile(fileext = ".gif"), width = 2, height = 2, progress = FALSE)
  "no error"
}, error = function(e) conditionMessage(e))
print(c(gif = ok, error = err))
ok && err != "no error"
