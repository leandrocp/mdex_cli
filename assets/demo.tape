Output assets/demo.gif

Set Shell bash
Set FontSize 16
Set Width 840
Set Height 640
Set Padding 20
Set Theme "Catppuccin Mocha"
Set TypingSpeed 60ms

Hide
Type `alias mdex="$PWD/_build/prod/ampoule/mdex-$(uname -m | sed s/arm64/aarch64/)-$(uname -s | tr A-Z a-z)"; unset NO_COLOR; clear`
Enter
Show

Sleep 500ms
Type "mdex assets/demo.md"
Sleep 500ms
Enter
Sleep 6s
