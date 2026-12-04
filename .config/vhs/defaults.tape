# Shared VHS recording defaults, sourced at the top of each demo tape:
#   Output demo.gif
#   Source "/Users/pedro/.config/vhs/defaults.tape"
# Settings must appear before any non-setting command, so keep the Source
# line at the top of the tape, right after the Output lines.
#
# Recorded at 2x (28px font on a 2200x1300 canvas): viewers downscale the
# render, which gives Retina-style text sharpness that 1x recordings lack.
# GIF outputs still carry the 256-color dithering inherent to the format;
# prefer the .mp4 output when viewing or sharing as video.
Set Shell "zsh"
Set FontSize 28
Set Width 2200
Set Height 1300
Set Theme "GruvboxDarkHard"
Set TypingSpeed 30ms
Set Padding 30
Set WindowBar "Colorful"
Set BorderRadius 16
Set Framerate 30
