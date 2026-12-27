<p align="center"><a href="README.md">Home</a> &nbsp;·&nbsp; <a href="docs/build.md">Build</a> &nbsp;·&nbsp; <a href="docs/verification.md">Tests</a> &nbsp;·&nbsp; <a href="docs/parity.md">Windows comparison</a></p>

# Contributing to 7-Zip for macOS

## Report an issue

[Report a bug](https://github.com/Leeksov/7zip-macos/issues/new?template=bug.yml) or [suggest an improvement](https://github.com/Leeksov/7zip-macos/issues/new?template=feature.yml). For archive issues, try to reproduce the behavior with a few small, disposable files. Include the archive format, compression method and whether filenames are encrypted.

Public issues are visible to everyone. Remove personal paths, passwords and private file contents from screenshots or logs. A short set of reproduction steps is usually more useful than a large archive.

## Make a change

[Build the app](docs/build.md#build-from-source) from your branch. The [source map](docs/build.md#source-map) identifies the files behind each feature.

| If you change… | Start with… |
| --- | --- |
| Compression, extraction or passwords | `./Tests/test.sh` and `./Tests/Overwrite.sh` |
| File operations or archive updates | `./Tests/actions.sh` and `./Tests/Mutation.sh` |
| Finder integration | `./Tests/Finder.sh` and a manual Finder check when available |
| The file list or scrolling | `./Tests/Listing.sh` and `./Tests/Refresh.sh` with the window visible |
| Packaging | `./packaging/package.sh` and a read-only mount of the resulting image |
| Documentation | `python3 Tests/docs.py` |

See [all test suites](docs/verification.md#reproduce-the-checks). For a UI change, include a screenshot with sample data, the macOS version and the appearance you tested. For changes to archive writes, describe what happens if the user cancels or the operation fails.

## Translations

Edit the [language sources](Mac/Languages/Source) and regenerate the catalogs with `python3 Mac/Languages/Source/generate.py`. Check the changed strings in context, especially long menu labels and right-to-left layouts.
