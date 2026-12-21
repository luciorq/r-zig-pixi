# magick (row smoke `@magick.R`): ImageMagick's version; on Windows also an
# SVG read, checked by its size. Until no-downloads it went through the
# downloaded bundle's librsvg (Rust objects with Control Flow Guard,
# chore-release-12 CI7, O-D11) and required rsvg; zig-imagemagick has no
# librsvg (rsvg FALSE) and reads it with ImageMagick's own MSVG coder.
cfg <- magick_config()
print(cfg[c("version", "rsvg", "cairo", "fontconfig")])
if (.Platform$OS.type == "windows") {
  svg <- '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10" fill="red"/></svg>'
  info <- image_info(image_read(charToRaw(svg)))
  print(info)
  info$width == 20 && info$height == 10
} else nzchar(as.character(cfg$version))
