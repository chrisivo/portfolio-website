# chrisiveson.com Project Notes

Chris Iveson's portfolio site: Next.js 16 on AWS, deployed with **SST v4**. Forked from ByteGrad's portfolio-website.

**This repository is public.** Never put secret values, email addresses, log contents or other private details in code, docs, commit messages or workflow logs.

## Git: Never Auto-Commit or Auto-Push

Never run `git commit` or `git push` unless the user explicitly asks. Finishing a task is not permission to commit. **Pushing a deploy tag is a push and a deploy.** The default branch is `master`.

## Scope documents

Planned work is written up in `ProjectNotes/scopes/` and moves through `pending/` → `in-progress/` (when implementation starts) → `completed/`. Each doc has a `Hashtag:`, which goes in the message of every commit made for it. A doc reaches `completed/` only after its acceptance tests pass and someone other than the implementer (a fresh agent) has reviewed the work against it.

## Layout

- `NextJsSite/`: the site. pnpm only; do not add a `package-lock.json`.
- `sst/`: the SST app. `sst.config.ts` defines everything; `infra/stages.ts` holds per-stage values.
- `.github/workflows/deploy.yml`, `tools/git/release.sh`: tag-triggered deploys.

## Stages and deploying

| Stage | Domain | Tag | Command |
|---|---|---|---|
| `sit` | `sit.chrisiveson.com` (noindex, no analytics) | `sit-YYYYMMDD-HHMMSS` | `git release-sit` (any pushed commit) |
| `prod` | `chrisiveson.com`, with `www` redirecting to it | `release-YYYYMMDD-HHMMSS` | `git release-prod` (commits on `master`; opens a GitHub issue and waits up to 6 hours for the owner to reply `approve` or `deny`) |

- Enable the aliases once per clone: `git config --local include.path ../tools/git/aliases.gitconfig`.
- `sst.config.ts` refuses to deploy `prod` outside CI. Preview with `cd sst && pnpm diff:sit` or `pnpm diff:prod`.
- GitHub Actions signs in to AWS through OIDC with one role per stage, `chrisiveson-github-deploy-{stage}`, created by `sst/scripts/create-github-deploy-roles.sh`. Each trusts one GitHub environment (`sit`, or `production` for prod), not tags, and can only touch its own stage. A new kind of AWS resource, or a recreated CloudFront KeyValueStore, cache policy or revalidation subscriber, needs that script updated or re-run first. Never add a `pull_request` trigger to the deploy workflow.

## Configuration

- **Public values** (domains, reCAPTCHA site key, Google Analytics ID): `sst/infra/stages.ts`. They reach the site as `NEXT_PUBLIC_*` at build time.
- **Secrets** (Resend token, mail addresses, reCAPTCHA secret): Secrets Manager, `chrisiveson-site-secrets-{stage}`. Owned outside SST, which only looks them up. Created by `sst/scripts/create-stage-secrets.sh` and filled in by hand.
- Only `NextJsSite/actions/sendEmail.ts` reads the secrets, when a message is sent. Do not read them in a page or layout: that would stop the page being static.

## Settings that look removable but are not

- `openNextVersion` in `sst.config.ts`: pinned to a version tested with this Next.js version. Change both together, on `sit` first.
- `outputFileTracingRoot` in `next.config.js`: must be the folder holding `pnpm-lock.yaml`, or OpenNext cannot find the build output.
- `images.qualities` in `next.config.js`: Next 16 only serves the listed qualities, and two components use 95.
- `override: true` in `zoneDns()`: certificate validation records outlive the certificates that made them, so a plain create can fail.
- `scrubSiteBuildEnvironment`: without it, SST stores the deployer's whole environment in its state in plain text.
- `applyRoleBoundary`: the deploy role can only create roles that carry the stage's permissions boundary.
- The hosted zone is managed by hand. Never create or import it in SST.
