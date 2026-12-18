# Drawbridge

A website should never know that you have a password manager until you explicitly ask
it to fill a password.

Drawbridge pairs a small Chrome extension with a Swift broker for macOS. One explicit
action requests a login for the current HTTPS origin. The native picker shows the
destination and requires Touch ID before retrieving the selected credential from 1Password.

[Browse the initial implementation and setup guide](https://github.com/ttulttul/drawbridge/tree/feat/drawbridge)
or [review the open pull requests](https://github.com/ttulttul/drawbridge/pulls).

[MIT license](LICENSE)
