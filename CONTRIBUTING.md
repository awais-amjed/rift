# Contributing to Rift

Thanks for wanting to help. Bug reports, questions, fixes and features are all
welcome.

## Reporting a bug

Open an [issue](https://github.com/awais-amjed/rift/issues) with your Rift
version, your system, and what happened. The easiest way is from the app:
**Settings → Help → Report a bug** attaches Rift's log for you.

**A security problem?** Please report it privately instead: the repository's
**Security** tab → **Report a vulnerability**.

## Sending a change

1. For anything bigger than a small fix, open an issue first so we can talk it
   through.
2. Build it with the steps in [Building it](README.md#building-it).
3. Before opening a pull request, check that these pass:

   ```bash
   flutter analyze
   flutter test
   ```

4. In the pull request, say what you changed and how you tested it.

If you want to know how the code is laid out and why, [`AGENTS.md`](AGENTS.md)
has the conventions and [`ARCHITECTURE.md`](ARCHITECTURE.md) the big picture.
Don't worry about getting every one right; review will point out anything that
needs changing.

Server, central and bot SDK code live in their own repositories, listed in the
[README](README.md#related-repositories).

## How pull requests are merged

GitHub holds a mirror of the main repository, so a pull request can't be
merged with GitHub's button. Your commits are applied to the main repository
with you kept as the author, and the pull request is closed once they show up
here.

## Licence

Rift is [GPL-3.0](LICENSE). By sending a pull request you agree that your
change is released under the same licence.
