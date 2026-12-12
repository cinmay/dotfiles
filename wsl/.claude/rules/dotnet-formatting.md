# Formatting .NET code before it is merged

Before committing C# changes that will go into a pull request, and before creating or updating the pull request,
check the formatting of the C# files you changed and fix what you introduced. The goal is code that Rider, Visual
Studio and `dotnet format` all leave as it is.

## What to run

From the repository root, on the `.cs` files changed against the base branch (for a stacked pull request, the
branch below it):

```zsh
files=($(git diff --name-only <base> -- '*.cs'))
dotnet format whitespace <solution>.sln --verify-no-changes --include $files 2>&1
dotnet format style <solution>.sln --verify-no-changes --severity info --include $files 2>&1
```

- **Split the file list.** In zsh, `$FILES` from a plain string is one word and `--include` then matches nothing,
  so the check passes without checking anything. Use an array as above, or `$=FILES`.
- **Read stderr.** `dotnet format` writes its findings to stderr; `2>&1` is required, also when a script captures
  the output.
- **Check that the check works.** If it reports nothing, make sure it can find something, for example by
  confirming that the file count is right or by running it on a file with a known finding.
- `--severity info` includes the suggestions the IDEs show as hints (such as collection expressions), not only
  warnings.
- If the repository has an `.editorconfig`, `dotnet format` uses it and its rules win over the defaults below.

## What to fix

1. **Everything on lines you added or changed:** whitespace, style findings, and lines longer than 120 characters
   (Rider's default hard wrap). Compare the reported line numbers with `git diff -U0 <base>`.
2. **Not pre-existing lines you did not touch**, even in files you changed. Reformatting them makes the pull
   request harder to review. Mention them instead; the developer decides whether they get a separate tidying
   commit or pull request.
3. When `dotnet format whitespace` (without `--verify-no-changes`) is used to apply fixes, review the diff and keep
   only the changes on your own lines.
4. Run the tests again after formatting, and in a stack, check each layer against the layer below it.
5. Commit formatting fixes in the layer that introduced the code, as a `style:` commit, and say in the summary what
   was run and what was left alone.
