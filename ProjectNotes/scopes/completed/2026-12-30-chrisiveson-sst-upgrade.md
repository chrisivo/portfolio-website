# Scope: chrisiveson.com on SST v4, deployed by tag

Date: 2026-12-30
Hashtag: #chrisiveson-sst-upgrade
Status: Completed 2026-12-31. The last two clean-ups, the old reCAPTCHA key and `chrisivo-github-token`, were closed 2027-01-01

> **Implementation standard.** Written so that a Sonnet-class engineer agent can implement it without further investigation. If a cited line has moved, find the named symbol; the design does not change. Anything not confirmed while scoping is marked **unconfirmed**.
>
> **Commit cadence.** One commit per unit (`B`, `C`, `D` …), after it builds and type-checks. This is the commit instruction for those units, not a push instruction. Append `#chrisiveson-sst-upgrade` to each commit message.
>
> **Release tasks.** §6 (unit G) is the release plan. Steps marked **Owner step** need the owner's action or explicit go-ahead at that moment.
>
> **This repository is public.** Never put secret values, email addresses or log contents in this doc, a commit or a workflow log.

## Summary

Replace the SST v2 (CDK/CloudFormation) app in `chrisiveson-sst/` with an SST **4.17.2** (Pulumi) app in `sst/`. Upgrade the site from Next.js 13.4.8 to 16.5.3. Replace the AWS CodePipeline with a GitHub Actions workflow that deploys when a tag is pushed: `sit-*` deploys `sit.chrisiveson.com`, `release-*` deploys `chrisiveson.com` after approval. Then retire the v2 stacks.

v4 is built and proven beside v2, so the live site is only interrupted while the domain moves between CloudFront distributions. Expect roughly the length of one deploy; the `sit` deploys in unit G1 will give a measured figure. v2 stays deployed, as the rollback, until the owner accepts v4.

**Do this first: unit A.** The v2 pipeline still has an active GitHub webhook on `master`. Until it is frozen, any push to `master`, including a push of this doc, may redeploy the v2 site.

## Related work

- `../ur-i.am` (sibling repo): SST 4.17.2 with `sst.aws.Nextjs`, tag deploys and OIDC. Its `scope-2026-10-12-sst-v4-migration-sit.md` is the precedent for this doc.
- `../codebox.co.uk` (sibling repo): SST 4.17.1, a smaller example of the same deploy pattern.

---

## 1. Facts established while scoping (2026-12-30)

### 1.1 The live site

| Fact | Detail |
|---|---|
| v2 stacks (eu-west-2) | `root-chrisiveson-sst-SecretsStack`, `-BuildPipelineStack`, `-NextAppsStack`; SST 2.39.6, stage `root`. No other application stacks remain in the account's CloudFormation, only `SSTBootstrap` and `CDKToolkit` |
| Site distribution | `E2RQEMSV2P0PS1` (`d2crsjmclrkl0m.cloudfront.net`), alias `chrisiveson.com` |
| Redirect distribution | `E2VLX6V4UJR2XP` (`d1g1vgfz6oimd.cloudfront.net`), alias `www.chrisiveson.com`; 301 to the apex, path kept, query string dropped |
| Hosted zone | `Z023649619AR106WK3FB4`, looked up by v2 and not owned by any stack. Holds NS, SOA, apex and `www` A/AAAA, and two ACM validation CNAMEs. **No MX or TXT records**, so the cut-over cannot affect email |
| Certificates | v2's two ACM certificates (us-east-1) expire 2027-03-01 |
| Lambda runtime | `nodejs18.x`, deprecated 2025-09-01. AWS blocks creates from 2027-07-29 and updates from 2027-08-31 |
| Secret | `chrisiveson-nextjs-site-secrets`, all six keys populated. Owned by `SecretsStack` with `DeletionPolicy: Delete`, so **removing v2 deletes it** |
| Pipeline | `ChrisIvesonPipeline`, last run 2024-04-03, `Succeeded`. The GitHub webhook is still active for `push`. Whether its stored GitHub token still works is **unconfirmed** |
| v4 bootstrap | `sst-state-uffsdrcwonec` and `sst-asset-uffsdrcwonec` exist, as does the GitHub OIDC provider. No bootstrap step is needed |
| GitHub repo | `chrisivo/portfolio-website`: public, a fork, default branch `master`, issues disabled, no environments, no tags. OIDC subject prefix `repo:chrisivo/portfolio-website` |

### 1.2 Problems this scope fixes

| # | Problem | Evidence |
|---|---|---|
| P1 | **The reCAPTCHA secret is written to CloudWatch in plain text** on each contact form submission that passes field validation. 47 such lines exist (2024-05-26 to 2026-03-31), in `/sst/lambda/…` log groups with no expiry | `NextJsSite/actions/sendEmail.ts:35-40`; count-only Logs Insights query |
| P2 | **Next.js 13.4.8 has many known vulnerabilities**, several rated high or critical, including Server Actions SSRF and image-optimizer advisories. Which of them are exploitable on this deployment is **unconfirmed** | `npm audit --omit=dev`: 28 vulnerable packages (2 critical, 20 high) |
| P3 | Failed emails can be reported to the visitor as sent: Resend returns `{ data, error }`, but the code only handles a thrown error | `sendEmail.ts:54-73` |
| P4 | A failed secret lookup is hidden. `getAwsSecrets` tests `err.code`, but AWS SDK v3 sets `err.name`, so every error falls through and returns `null` | `actions/getAwsSecrets.ts:30-50` |
| P5 | Every page view runs the Lambda (`cache-control: private, no-store`), about 31,000 invocations in December 2026 | Response headers; CloudWatch metrics |

### 1.3 Versions

| Package | Now | Target | Why |
|---|---|---|---|
| `sst` | ^2.39.6 | **4.17.2**, exact | Latest on npm, and the version ur-i.am runs |
| `next` | 13.4.8 | **16.5.3** | Latest |
| OpenNext | bundled with SST v2 | **4.3.1**, pinned through `openNextVersion` | Supports Next `>=16.5.2`, and its local build passes. 3.9.16 (ur-i.am's version) **fails** to bundle Next 16.5.3: it cannot resolve `@next/safe-image-optimization-*`. SST 4.17.2 deploying 4.3.1's output is **unconfirmed** until G1, though the output has the fields SST reads |
| Node | 18 | **24** | SST v4 default |

---

## 2. Decisions

| # | Decision | Reasoning |
|---|---|---|
| D1 | **Build v4 beside v2, then move the domain.** Do not tear down first | v4's generated names do not collide with v2's. The only shared things are the domain aliases and DNS records. Rollback stays available throughout |
| D2 | **Accept a short interruption at cut-over**: remove the aliases from v2, then deploy v4 with the domain | The owner accepts downtime. CloudFront's `update-domain-association` might avoid it, but AWS's guide and CLI help disagree on whether the source must be disabled first, and it would change the distribution outside Pulumi's state. Not worth it here |
| D3 | **Two stages, `sit` and `prod`**, matching ur-i.am's names. `sit` is at `sit.chrisiveson.com` with `noindex` | Proves the build, contact form and pipeline before the live site is touched. Idle cost is close to nil |
| D4 | **Upgrade Next.js in this scope** | See P2. SST would build Next 13 only through an old OpenNext (3.6.6), so skipping this means testing the migration twice |
| D5 | **New secrets, `chrisiveson-site-secrets-{stage}`, owned outside SST** and only looked up by it. The old secret is left for v2 | Same rule as ur-i.am: a deploy or teardown can never erase hand-entered values. v2 can later be deleted without a special case for its secret |
| D6 | **Create a new reCAPTCHA v3 key pair for v4** | P1: treat the old secret as exposed to anyone with log access. v2 keeps the old pair until it is retired, because it would log a new one too |
| D7 | **The reCAPTCHA site key and GA ID become committed config** | Both are already public in the page source. The layout then needs no secret, so the page can be prerendered and cached (P5) |
| D8 | *(Replaced by G5.)* **Approve prod with a GitHub Environment** (`prod`, required reviewer), not ur-i.am's approval issue | Required reviewers are free on public repos, and issues are disabled here. It also lets AWS trust the environment itself |
| D9 | **Prod does not require a prior `sit` deploy of the same commit**, unlike ur-i.am | Proportionate for a portfolio: a typo fix should not need two deploys. Prod must still be on `master` and approved |
| D10 | **Delete the v2 stacks through CloudFormation**, not `sst remove` | Avoids having to make the 2024 toolchain run again, and lets the DNS records be retained first (H2) |
| D11 | **Scrub the build environment from Pulumi state**, as ur-i.am does | SST copies the deployer's whole `process.env` into state in plain text. `sst.config.ts` must do this before creating the site |

## 3. Non-goals

- Tailwind 4, TypeScript 6+, ESLint 10, or any redesign or copy change beyond the "This Site" link.
- A reCAPTCHA score threshold, cookie consent for Google Analytics, alarms, or a WAF. Worth considering separately.
- Renaming `NextJsSite/`, or renaming `master` to `main`.
- Deleting `SSTBootstrap`, `CDKToolkit` or their buckets. They look unused once v2 goes, but they are account-wide.
- Any change to ur-i.am or codebox.co.uk resources, which share this AWS account.

## 4. Target layout

```
.github/workflows/deploy.yml
CLAUDE.md
ProjectNotes/scopes/{pending,in-progress,completed}/
NextJsSite/                            the site (upgraded in place)
sst/
  .gitignore                           node_modules/ and .sst/
  .node-version                        24
  package.json  pnpm-lock.yaml  tsconfig.json  sst-env.d.ts
  sst.config.ts
  infra/stages.ts
  infra/build-env-scrub.ts
  scripts/create-stage-secrets.sh
  scripts/create-github-deploy-role.sh
  scripts/v2-aliases.sh                temporary, deleted in H5
tools/git/release.sh
tools/git/aliases.gitconfig
```

`chrisiveson-sst/` is deleted in unit D. Its `packages/` folder is unused SST template code, and D10 means the v2 source is not needed for teardown. It stays in git history.

---

## 5. Implementation units

Work on branch `scope/chrisiveson-sst-upgrade`.

### A. Freeze the v2 pipeline

**Owner step** (changes live AWS): before anything is pushed to `master`.

```bash
aws codepipeline disable-stage-transition --region eu-west-2 \
  --pipeline-name ChrisIvesonPipeline --stage-name Build \
  --transition-type Inbound --reason "Frozen for SST v4 migration"
```

**Verify:** `aws codepipeline get-pipeline-state --region eu-west-2 --name ChrisIvesonPipeline` shows `inboundTransitionState.enabled: false` for `Build`. A push can then fetch source but cannot deploy.

### B. Upgrade the site to Next.js 16

**B1. `NextJsSite/package.json`.** Use pnpm only and delete `package-lock.json`. Add `"packageManager": "pnpm@10.33.2"`.

| Package | Target |
|---|---|
| `next`, `@next/third-parties`, `eslint-config-next` | `16.5.3` |
| `react`, `react-dom` | `19.3.1` |
| `@types/react`, `@types/react-dom` | `^19` |
| `@types/node` | `^24` |
| `typescript` | `^5.9` (`eslint-config-next` needs `<6.1`) |
| `eslint` | `^9` |
| `next-recaptcha-v3` | `^1.5.3` |
| `framer-motion` | `^15.0.3` |
| `react-intersection-observer` | `^11.0.1` |
| `react-vertical-timeline-component` | `^4.0.0` |
| `react-icons` | `^5.7.0` |
| `react-hot-toast` | `^2.6.1` |
| `resend` | `^6.51.2` |
| `@react-email/components`, `@react-email/tailwind` | `^1.0.12`, `^2.0.7` |
| `@react-email/render` | latest (peer of `resend`) |
| `tailwindcss` | `3.4.19` |

Leave `clsx`, `postcss` and `autoprefixer` on their current majors. Remove `@opentelemetry/api`, which the site does not import, if the build passes without it. Scripts: `"build": "next build --webpack"` (as ur-i.am, the bundler proven with this OpenNext version) and `"lint": "eslint ."` (`next lint` no longer exists).

**B2. `NextJsSite/next.config.js`.** Replace the contents:

```js
/** @type {import('next').NextConfig} */
const nextConfig = {
  output: "standalone",
  // OpenNext resolves paths from the folder holding pnpm-lock.yaml, which is this one.
  outputFileTracingRoot: __dirname,
  // Next 16 only serves the qualities listed here; intro.tsx and project.tsx use 95.
  images: { qualities: [75, 95] },
};

module.exports = nextConfig;
```

`experimental.serverActions` goes because Server Actions are now standard. The `images.unsplash.com` pattern goes because nothing uses it.

**B3. `NextJsSite/components/submit-btn.tsx:3`.** `import { useFormStatus } from "react-dom";`

**B4. ESLint.** Delete `.eslintrc.json` at the repo root and in `NextJsSite/`. Create `NextJsSite/eslint.config.mjs`:

```js
import nextVitals from "eslint-config-next/core-web-vitals";

const config = [
  ...nextVitals,
  { rules: { "react/no-unescaped-entities": "off" } },
  { ignores: [".next/**", ".open-next/**", "next-env.d.ts"] },
];

export default config;
```

If the new React Hooks rules flag existing code such as `context/theme-context.tsx:35`, fix it only where behaviour stays identical. Otherwise turn that rule off with a comment.

**B5. Types and leftovers.**

- Accept the changes `next build` makes to `tsconfig.json`, and set `"moduleResolution": "bundler"`.
- Delete `NextJsSite/sst-env.d.ts`, which points at the v2 app.
- Keep the owner's existing uncommitted edit to `email/contact-form-email.tsx` and include it in this commit.

**Verify:** `pnpm install`, `pnpm lint`, `pnpm exec tsc --noEmit` and `pnpm build` pass, and `pnpm audit --prod` reports no high or critical advisory for `next`. Run `pnpm start` and compare each section with the live site at 1280 px and 390 px, in light and dark themes.

### C. Configuration, secrets and the contact form

**C1. Move `actions/getAwsSecrets.ts` to `NextJsSite/lib/site-secrets.ts`.** Replace the contents. Errors now surface (P4):

```ts
import { SecretsManager } from "@aws-sdk/client-secrets-manager";
import type { ISiteSecrets } from "@/types";

const client = new SecretsManager({ region: process.env.SITE_SECRETS_REGION });

export const getSiteSecrets = async (): Promise<ISiteSecrets> => {
  const { SecretString } = await client.getSecretValue({
    SecretId: process.env.SITE_SECRETS_ARN,
  });

  if (!SecretString) {
    throw new Error("Site secret has no string value");
  }

  return JSON.parse(SecretString) as ISiteSecrets;
};
```

**C2. `NextJsSite/types/index.ts`.** Replace `ISiteConfig` with `ISiteSecrets`, holding `resendToken`, `mailFromAddr`, `mailToAddr` and `recaptchaSecretKey`, all `readonly string`.

**C3. `NextJsSite/app/layout.tsx`.** Remove the `getAwsSecrets` import and the call at line 26, and make `RootLayout` a plain function. Use:

```tsx
<ReCaptchaProvider reCaptchaKey={process.env.NEXT_PUBLIC_RECAPTCHA_SITE_KEY}>
```

```tsx
{process.env.NEXT_PUBLIC_GA_ID && (
  <GoogleAnalytics gaId={process.env.NEXT_PUBLIC_GA_ID} />
)}
```

**C4. `NextJsSite/actions/sendEmail.ts`.** Validate the fields first. Then replace everything from the secret lookup onwards with:

```ts
  try {
    const secrets = await getSiteSecrets();

    // POST body, so the secret never appears in a URL. Never log it or the token.
    const verification = await fetch(
      "https://www.google.com/recaptcha/api/siteverify",
      {
        method: "POST",
        body: new URLSearchParams({
          secret: secrets.recaptchaSecretKey,
          response: reCaptchaToken,
        }),
      },
    );
    const { success } = (await verification.json()) as { success: boolean };

    if (!success) {
      return { error: "Invalid reCaptcha response" };
    }

    const { error } = await new Resend(secrets.resendToken).emails.send({
      from: `Contact Form <${secrets.mailFromAddr}>`,
      to: secrets.mailToAddr,
      subject: "Message from contact form",
      replyTo: senderEmail,
      react: React.createElement(ContactFormEmail, { message, senderEmail }),
    });

    if (error) {
      console.error("Resend rejected the message:", error.name);
      return { error: "Your message could not be sent. Please try again later." };
    }

    return {};
  } catch (error: unknown) {
    console.error("Contact form failed:", getErrorMessage(error));
    return { error: "Your message could not be sent. Please try again later." };
  }
```

Declare the return type as `Promise<{ error?: string }>`; `components/contact.tsx` only reads `error`. Check `replyTo` against the installed `resend` types.

**C5. `NextJsSite/components/thissite.tsx:48`.** Change the link to `https://github.com/chrisivo/portfolio-website/tree/master/sst`.

**C6. Local development.** Update the owner's gitignored `NextJsSite/.env` to hold `SITE_SECRETS_ARN` (the `sit` secret), `SITE_SECRETS_REGION`, `NEXT_PUBLIC_RECAPTCHA_SITE_KEY` and an empty `NEXT_PUBLIC_GA_ID`.

**Verify:** `pnpm build` lists `/` as static (`○`). `grep -rn "getAwsSecrets\|ISiteConfig" NextJsSite --exclude-dir=node_modules --exclude-dir=.next --exclude-dir=.open-next` finds nothing.

### D. The SST v4 app

Delete `chrisiveson-sst/` and create `sst/`.

**D1. `sst/package.json`** (then `pnpm install && pnpm sst install`):

```json
{
  "name": "chrisiveson-sst",
  "version": "0.0.0",
  "private": true,
  "type": "module",
  "packageManager": "pnpm@10.33.2",
  "scripts": {
    "diff:sit": "sst diff --stage sit",
    "diff:prod": "sst diff --stage prod",
    "typecheck": "tsc --noEmit"
  },
  "devDependencies": {
    "@types/node": "^24",
    "sst": "4.17.2",
    "typescript": "^5"
  }
}
```

Copy `tsconfig.json` from `../ur-i.am/sst/`.

**D2. `sst/infra/stages.ts`:**

```ts
// chrisiveson.com. Created by hand and never managed by SST, so `sst remove` cannot delete it.
const HOSTED_ZONE_ID = "Z023649619AR106WK3FB4";

export interface StageConfig {
  domain: string | null; // null: no custom domain, CloudFront URL only
  redirects: string[];
  recaptchaSiteKey: string; // public
  gaId: string; // public; "" sends nothing
  noindex: boolean;
}

const RECAPTCHA_SITE_KEY = "[ new v3 site key from G0 ]";

const STAGES: Record<string, StageConfig> = {
  sit: {
    domain: "sit.chrisiveson.com",
    redirects: [],
    recaptchaSiteKey: RECAPTCHA_SITE_KEY,
    gaId: "",
    noindex: true,
  },
  prod: {
    domain: null, // set to "chrisiveson.com" at cut-over (G3)
    redirects: ["www.chrisiveson.com"],
    recaptchaSiteKey: RECAPTCHA_SITE_KEY,
    gaId: "G-RGYW8M2KTR",
    noindex: false,
  },
};

export const getStageConfig = (stage: string): StageConfig => {
  const config = STAGES[stage];
  if (!config) {
    throw new Error(`Unknown stage "${stage}". Use one of: ${Object.keys(STAGES).join(", ")}`);
  }
  return config;
};

// override: the apex and www records, and ACM's validation CNAMEs, already exist from v2.
export const zoneDns = () => sst.aws.dns({ zone: HOSTED_ZONE_ID, override: true });
```

Without `override`, Route 53 rejects the existing records part-way through the deploy, and `sst diff` does not warn about it (found in ur-i.am's migration).

**D3. `sst/infra/build-env-scrub.ts`.** Copy from `../ur-i.am/sst/infra/build-env-scrub.ts` unchanged.

**D4. `sst/sst.config.ts`:**

```ts
/// <reference path="./.sst/platform/config.d.ts" />

export default $config({
  app(input) {
    return {
      name: "chrisiveson",
      home: "aws",
      removal: input?.stage === "prod" ? "retain" : "remove",
      protect: input?.stage === "prod",
      providers: { aws: { region: "eu-west-2" } },
    };
  },
  async run() {
    const { getStageConfig, zoneDns } = await import("./infra/stages");
    const config = getStageConfig($app.stage);

    const mutates = ["deploy", "remove", "refresh"].includes($cli.command);
    const isRelease =
      process.env.GITHUB_ACTIONS === "true" &&
      process.env.GITHUB_REF_NAME?.startsWith("release-");
    if ($app.stage === "prod" && mutates && !isRelease) {
      throw new Error("prod is deployed only by CI from a release-* tag (git release-prod).");
    }

    // Owned outside SST (scripts/create-stage-secrets.sh): looked up, never written.
    const secret = aws.secretsmanager.getSecretOutput({
      name: `chrisiveson-site-secrets-${$app.stage}`,
    });

    const environment = {
      SITE_SECRETS_ARN: secret.arn,
      SITE_SECRETS_REGION: "eu-west-2",
      NEXT_PUBLIC_RECAPTCHA_SITE_KEY: config.recaptchaSiteKey,
      NEXT_PUBLIC_GA_ID: config.gaId,
    };

    // Must run before the site is created: it only affects resources registered after it.
    const { scrubSiteBuildEnvironment } = await import("./infra/build-env-scrub");
    scrubSiteBuildEnvironment(Object.keys(environment));

    const site = new sst.aws.Nextjs("ChrisIvesonSite", {
      path: "../NextJsSite",
      openNextVersion: "4.3.1",
      dev: false,
      server: { runtime: "nodejs24.x", timeout: "20 seconds" },
      ...(config.domain
        ? { domain: { name: config.domain, redirects: config.redirects, dns: zoneDns() } }
        : {}),
      environment,
      permissions: [
        { actions: ["secretsmanager:GetSecretValue"], resources: [secret.arn] },
      ],
      ...(config.noindex
        ? {
            edge: {
              viewerResponse: {
                injection: `event.response.headers["x-robots-tag"] = { value: "noindex, nofollow" };`,
              },
            },
          }
        : {}),
    });

    return { url: site.url };
  },
});
```

Argument names were checked against ur-i.am's working use and its installed 4.17.2 source. After `pnpm sst install`, `sst/.sst/platform/src/components/aws/` is the authority.

**D5. `sst/scripts/create-stage-secrets.sh sit|prod`.** Model it on ur-i.am's script of the same name. It must:

- do nothing if `chrisiveson-site-secrets-{stage}` exists, except list the keys that still hold a placeholder;
- otherwise create it, copying `resendToken`, `mailFromAddr` and `mailToAddr` from `chrisiveson-nextjs-site-secrets` and setting `recaptchaSecretKey` to `[ value needed ]`;
- print key names only, never values, and never pass values as command arguments: pipe `jq` output to `--secret-string file:///dev/stdin`.

**Verify:** `pnpm typecheck` passes. After G0, `pnpm diff:sit` lists only creates and `pnpm diff:prod` runs without error.

### E. Tag-triggered deploys

**E1. `.github/workflows/deploy.yml`:**

```yaml
name: deploy

# Tags come from `git release-sit` / `git release-prod` (tools/git/release.sh):
# sit-YYYYMMDD-HHMMSS deploys sit, release-YYYYMMDD-HHMMSS deploys prod.
on:
  push:
    tags: ["sit-*", "release-*"]

permissions:
  contents: read

jobs:
  resolve:
    runs-on: ubuntu-latest
    outputs:
      stage: ${{ steps.stage.outputs.stage }}
    steps:
      - name: Determine stage from tag
        id: stage
        run: |
          case "$GITHUB_REF_NAME" in
            sit-*)     echo "stage=sit"  >> "$GITHUB_OUTPUT" ;;
            release-*) echo "stage=prod" >> "$GITHUB_OUTPUT" ;;
            *)         echo "::error::Unrecognised tag: $GITHUB_REF_NAME"; exit 1 ;;
          esac

      - uses: actions/checkout@v7.0.1
        if: steps.stage.outputs.stage == 'prod'
        with:
          fetch-depth: 0

      # release.sh checks this too, but a tag can be pushed by hand.
      - name: Prod tags must point at a commit on master
        if: steps.stage.outputs.stage == 'prod'
        run: |
          if ! git merge-base --is-ancestor "$GITHUB_SHA" origin/master; then
            echo "::error::$GITHUB_REF_NAME points at $GITHUB_SHA, which is not on master."
            exit 1
          fi

  deploy:
    needs: resolve
    runs-on: ubuntu-latest
    timeout-minutes: 60
    # `prod` waits here for the required reviewer. The AWS role trusts these environments only.
    environment: ${{ needs.resolve.outputs.stage }}
    concurrency:
      group: deploy-${{ needs.resolve.outputs.stage }}
      cancel-in-progress: false
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/checkout@v7.0.1

      - uses: pnpm/action-setup@v6.1.0
        with:
          version: 10.33.2

      - uses: actions/setup-node@v7.0.0
        with:
          node-version: "24"
          cache: pnpm
          cache-dependency-path: "**/pnpm-lock.yaml"

      - name: Install, lint and type-check the site
        working-directory: NextJsSite
        run: |
          pnpm install --frozen-lockfile
          pnpm lint
          pnpm exec next typegen
          pnpm exec tsc --noEmit

      - name: Install SST
        working-directory: sst
        run: pnpm install --frozen-lockfile

      - uses: aws-actions/configure-aws-credentials@v6.3.0
        with:
          role-to-assume: ${{ vars.AWS_DEPLOY_ROLE_ARN }}
          aws-region: eu-west-2

      # `sst deploy` also runs the Next.js build, through OpenNext.
      - name: Deploy
        working-directory: sst
        env:
          GITHUB_TOKEN: ${{ github.token }} # Pulumi plugin lookups
        run: pnpm sst deploy --stage ${{ needs.resolve.outputs.stage }}

      - name: Show SST log on failure
        if: failure()
        run: tail -n 150 sst/.sst/log/sst.log || true
```

If the pinned pnpm in `package.json` and the `version` input conflict, remove the input.

**E2. `sst/scripts/create-github-deploy-role.sh`.** Adapt ur-i.am's script:

- `REPO="chrisivo/portfolio-website"`, `ROLE_NAME="chrisiveson-github-deploy"`.
- **The trust condition differs.** A job that names an environment gets an environment subject, not a tag one, so ur-i.am's `ref:refs/tags/…` patterns would never match. Use `StringEquals` on `sub` with exactly `${sub_prefix}:environment:sit` and `${sub_prefix}:environment:prod`.
- Attach `PowerUserAccess`, plus an inline policy allowing `iam:*` on `role/chrisiveson-*`, `policy/chrisiveson-*` and `role/ChrisIvesonSite*`. The last covers roles whose names are too long for SST's usual prefix, which broke ur-i.am's first prod deploy.
- Create the two environments through `gh api`. `sit` accepts only `sit-*` tags. `prod` accepts only `release-*` tags and requires `chrisivo` as reviewer, with self-review allowed. **Create both before the role**, so the role never trusts an unrestricted environment.
- Set the repository variable `AWS_DEPLOY_ROLE_ARN`.

`PowerUserAccess` reaches the whole account, which ur-i.am and codebox.co.uk share. The protection is that only someone who can push a tag to this repo can use the role. Do not add a `pull_request` trigger to this workflow.

**E3. `tools/git/release.sh sit|prod [--dry-run]`.** Based on ur-i.am's script, without its submodule and `verified-sit-*` checks (D9). It must:

- refuse a dirty tree;
- refuse a commit that is not on any remote branch;
- for `prod`, refuse a commit that is not on `origin/master`;
- create and push an annotated tag, `sit-YYYYMMDD-HHMMSS` or `release-YYYYMMDD-HHMMSS`, then print the Actions URL.

`tools/git/aliases.gitconfig` defines `release-sit` and `release-prod`. Enable once per clone: `git config --local include.path ../tools/git/aliases.gitconfig`.

**Verify:** `actionlint` passes on the workflow if installed. `release.sh prod --dry-run` on the scope branch is refused.

### F. Project documentation

**F1. Root `CLAUDE.md`**, short, with these conventions from ur-i.am:

- never commit or push unless asked; pushing a deploy tag counts as a push;
- the scope lifecycle `pending/` → `in-progress/` → `completed/`, with the hashtag in commit messages, and an independent review before `completed/`;
- repo layout; the two stages; how to deploy; where configuration lives (public values in `sst/infra/stages.ts`, secrets in Secrets Manager outside SST);
- why `openNextVersion`, `outputFileTracingRoot` and `override: true` are set;
- the repo is public, so nothing sensitive goes in docs.

**F2. `NextJsSite/README.md`.** Replace any setup or deploy instructions that no longer apply.

---

## 6. Release plan (unit G)

### G0. Prerequisites

1. **Owner step:** in the Google reCAPTCHA admin console, create a new **v3** key for `chrisiveson.com` (this covers subdomains) and add `localhost` for local testing. Give the site key to the engineer for `stages.ts`.
2. **Owner go-ahead:** run `sst/scripts/create-stage-secrets.sh sit`, then `prod`.
3. **Owner step:** put the new reCAPTCHA secret into `recaptchaSecretKey` in both secrets, using the AWS console.
4. **Owner go-ahead:** run `sst/scripts/create-github-deploy-role.sh`.

### G1. Deploy and test `sit`

Push the scope branch and run `git release-sit`. Run acceptance tests 1 to 5. Note the deploy step's duration, which is the estimate for the outage.

If SST cannot deploy OpenNext 4.3.1's output, use Next `16.1.x` at its newest patch with OpenNext 3.9.16, and check `pnpm audit` before accepting it.

### G2. Deploy `prod` without the domain

Confirm unit A is in place, land the branch on `master`, then run `git release-prod` and approve it. `domain` is still `null`, so this creates everything at a CloudFront URL while v2 serves the live site. Check the page and images there. The contact form will fail reCAPTCHA on that hostname; that is expected.

### G3. Cut over

`sst/scripts/v2-aliases.sh strip|restore` handles the two v2 distributions. For each of `E2RQEMSV2P0PS1` and `E2VLX6V4UJR2XP`:

- `strip` saves the current config to `~/.config/chrisiveson/v2-{id}.json`, never overwriting an existing file. It then sets `Aliases` to `{"Quantity": 0}`, leaves everything else unchanged, and calls `update-distribution` with the current ETag.
- `restore` puts back the saved `Aliases` using a fresh ETag, then upserts the apex and `www` A/AAAA alias records to the v2 distributions (CloudFront's alias zone ID is `Z2FDTNDATAQYW2`).

Steps:

1. Commit `domain: "chrisiveson.com"` for `prod` in `stages.ts`. Push to `master` and run `git release-prod`. **Do not approve yet.**
2. **Owner step:** choose the moment. The interruption starts now: run `v2-aliases.sh strip`.
3. When both v2 distributions show no aliases, **owner step:** approve the waiting deploy. It issues the certificates, attaches the domain, creates the `www` redirect and repoints DNS.
4. Run acceptance tests 6 to 8.

### G5. Move prod approval to a GitHub issue (after G3 passes)

Owner decision, 2026-12-30. Replaces D8's approval button with ur-i.am's method.

1. Turn on Issues for the repository.
2. In `deploy.yml`, add an `approve` job between `resolve` and `deploy`, copied from `../ur-i.am/.github/workflows/build-deploy-uriam.yaml`: `trstringer/manual-approval@v1.13.1`, approver `${{ github.repository_owner }}`, `issues: write`, 60-minute timeout, prod only. `deploy` then needs `[resolve, approve]` and runs when `approve` succeeded or was skipped.
3. Remove the required reviewer from the `prod` environment, and from `create_environment prod` in `create-github-deploy-role.sh`. **Keep the environment and its `release-*` rule**, because the AWS role trusts them.
4. Update `CLAUDE.md` and the message in `release.sh`.

Do step 3 only once step 2 is on `master`, so prod is never without approval. **Verify** with a real release: `deny` stops it, and `approve` deploys it.

### G4. Rollback (until unit H starts)

1. Release the domain from v4: revert the `domain` commit and run `git release-prod`. If CI is what failed, remove the aliases from the v4 distributions by hand instead.
2. Run `v2-aliases.sh restore`.
3. Check that `https://chrisiveson.com` returns 200 and `www` returns 301.

CloudFront does not allow two distributions to hold the same alias, so step 1 must finish first.

---

## 7. Retire v2 (unit H)

Destructive. Start only after the owner accepts v4, with at least 48 hours of normal service. Each of H1 to H4 needs the **owner's go-ahead**.

**H1. Pipeline.** Delete `root-chrisiveson-sst-BuildPipelineStack`. If the webhook cannot be deregistered because the old GitHub token is dead, delete the hook with `gh api -X DELETE repos/chrisivo/portfolio-website/hooks/{id}` and retry. Its artifacts bucket (`root-chrisiveson-sst-buil-…`, 6 objects) is retained by the stack: list the contents, then delete it.

**H2. Protect the live DNS records before deleting the site stack.** `NextAppsStack` still lists the apex and `www` A/AAAA records as its own. Deleting it as it stands could remove the records v4 now uses.

1. Save the deployed template (`aws cloudformation get-template`).
2. On its four `AWS::Route53::RecordSet` resources, add `"DeletionPolicy": "Retain"` and a new `Metadata` entry, `"RetainedFor": "sst-v4"`. The `Metadata` entry guards against CloudFormation treating a policy-only change as no update.
3. The template exceeds the 51,200-byte inline limit, so upload it to `cdk-hnb659fds-assets-830977809353-eu-west-2`. Create a **change set** with the existing parameters and capabilities.
4. **Execute it only if every listed change is one of those four records, with no replacement and no property change.** Otherwise stop and report.
5. Fetch the template again and confirm all four records show `Retain`.

**H3. Delete the site stack.** Delete `root-chrisiveson-sst-NextAppsStack` and wait for it to finish. Then confirm that the four records still point at v4, that both ACM validation CNAMEs remain (v4's certificates renew through them), and that the live site works.

**H4. Remaining data.**

- Confirm both new secrets have no placeholders and that the contact form works. Then delete `root-chrisiveson-sst-SecretsStack`, which deletes the old secret.
- Delete every log group under `/sst/lambda/root-chrisiveson-sst-` and `/aws/lambda/root-chrisiveson-sst-`. List them first. This removes the logged reCAPTCHA secrets (P1).
- **Owner step (closed 2027-01-01, see the log):** delete the old reCAPTCHA key in Google's console. Revoke the GitHub token held in `chrisivo-github-token`, then delete that secret once nothing else is found to use it.

**H4a. Leftovers outside the three stacks.** Added 2026-12-30 after the owner asked for AWS to hold nothing from SST v2 for this site. Look at each before deleting it.

- The five `/aws/codebuild/ChrisIvesonPipelineBuildDep-*` log groups.
- The unused, expired `www.chrisiveson.com` certificate in us-east-1, and any v2 certificate H3 leaves behind.
- The SSM parameter `/sst/chrisiveson-sst/root/NextjsSite/ChrisIvesonNextJSSite/url`, if H3 leaves it.
- Any `root-chrisiveson-sst-*` bucket, role or function that is left.
- **Account-wide, so ask separately:** `SSTBootstrap` and its bucket in eu-west-2, the `DELETE_FAILED` `SSTBootstrap` record in us-east-1, and `CDKToolkit` with its bucket and container repository. Checked 2026-12-30 across all 17 enabled regions: the only app stacks left that use them are this site's three. The owner's other v2 and CDK projects have no stacks in this account now, but deploying one again would need the tooling bootstrapped again. Delete after H3 and H4, because H2 uses the `CDKToolkit` bucket and the three stacks' deletion uses its execution role. Both buckets need emptying first.
- **Keep:** `sst-asset-*`, `sst-state-*`, `/sst/bootstrap` and `/sst/passphrase/*`. They belong to SST v4 and are shared with the owner's other sites. **`/sst/bootstrap` looks like v2 but holds v4's bucket names; deleting it would cut v4 off from its state.**

**Verify:** list stacks, functions, roles, buckets, log groups, certificates, parameters, secrets and distributions again. Nothing named `root-chrisiveson-sst-*`, `chrisiveson-nextjs-site-secrets` or `ChrisIvesonPipeline*` remains.

**H5. Repo tidy-up.** Delete `sst/scripts/v2-aliases.sh`.

---

## 8. Edge cases and risks

| Risk | Handling |
|---|---|
| A push to `master` redeploys v2 | Unit A first |
| The alias is still attached to v2 when v4 deploys | CloudFront refuses with `CNAMEAlreadyExists`. Finish `strip`, then re-run the failed job |
| The certificate stays pending | The zone's existing validation CNAMEs are reused through `override: true`. If still pending after 15 minutes, compare the CNAME in ACM with the zone |
| The deploy fails part-way through the cut-over | Fix and re-run, since Pulumi resumes from its state. If it is not fixed within about 30 minutes, roll back (G4) |
| `AccessDenied` on an IAM role in CI | A role name outside the E2 patterns. Add that exact prefix, never `*` |
| Visitors hold cached v2 HTML | v2 sends `no-store` for pages, so none should be cached |
| The site key and secret do not match | Every contact submission fails with "Invalid reCaptcha response". Test 3 catches this on `sit` |
| Old CV links | The files in `public/` do not move. Test 2 checks both PDFs |

## 9. Acceptance Tests

**Prerequisites:** AWS CLI access to the account, an authenticated `gh`, and a browser. Tests 1 to 5 run on `sit` after G1. Tests 6 to 8 run on prod after G3. Test 9 runs after H.

#### Test 1 — Tag deploys `sit`

1. Run `git release-sit` from the pushed scope branch.
2. Watch the run with `gh run watch`.

**Expect:** the run succeeds with no approval prompt. `https://sit.chrisiveson.com` returns 200 with `x-robots-tag: noindex, nofollow`.

**Tester:**

#### Test 2 — Page parity

1. Compare `sit` with `https://chrisiveson.com` at 1280 px and 390 px, in light and dark themes.
2. Click each navigation link and read the browser console.
3. Request `/CV.pdf` and `/downloads/CIveson-CV-20231116-Public-3.pdf`.

**Expect:** same sections, images and timeline; navigation highlights the right section; no console errors; both PDFs return 200 as `application/pdf`.

**Tester:**

#### Test 3 — Contact form

1. Submit the form on `sit` with a unique marker in the message.
2. **Owner step:** confirm the email arrived and that replying addresses the sender. Only the owner can see that inbox.

**Expect:** a success toast. The server function's log contains neither the reCAPTCHA token nor any value from the site secret.

**Tester:**

#### Test 4 — Contact form failure is reported

1. Locally, run the site against a stubbed Resend response of `{ data: null, error: { name: "validation_error" } }`, and submit the form. Remove the stub afterwards.
2. Locally, set `SITE_SECRETS_ARN` to a name that does not exist, and submit again.

**Expect:** both show "Your message could not be sent. Please try again later." and neither shows a success toast.

**Tester:**

#### Test 5 — Caching, runtime and drift

1. Request the `sit` home page twice and compare the headers.
2. List the runtimes of Lambda functions whose names start `chrisiveson-sit-`.
3. Run `pnpm diff:sit`.

**Expect:** the second response is a CloudFront hit, and `cache-control` is not `private, no-store`. The site's functions use `nodejs24.x`. The diff shows no infrastructure changes beyond the site's build steps.

**Tester:**

#### Test 6 — Prod is gated

1. Run `tools/git/release.sh prod --dry-run` from a commit that is not on `master`.
2. Inspect the `release-*` run from G3 before it is approved.

**Expect:** the script refuses. The run's `deploy` job is `waiting` on the `prod` environment and has run no steps.

**Tester:**

#### Test 7 — Live site on v4

1. Request `https://chrisiveson.com` and `https://www.chrisiveson.com/CV.pdf`.
2. Look up the apex and `www` records in Route 53.
3. Repeat Test 2's checks on the live site, and confirm that Google Analytics loads with the prod ID.

**Expect:** 200 with no `x-robots-tag`; a 301 to `https://chrisiveson.com/CV.pdf`; records point at the v4 distributions, not `d2crsjmclrkl0m` or `d1g1vgfz6oimd`.

**Tester:**

#### Test 8 — Live contact form

1. Submit the live form with a unique marker.
2. **Owner step:** confirm the email arrived.

**Expect:** a success toast and a delivered email.

**Tester:**

#### Test 9 — v2 is gone and the site still works

1. List CloudFormation stacks whose names contain `chrisiveson`.
2. List log groups under the two prefixes in H4.
3. Repeat Tests 7 and 8.

**Expect:** no stacks, no log groups, and both tests pass.

**Tester:**

---

## 10. Owner decisions (confirmed 2026-12-30)

1. **A `sit` stage at `sit.chrisiveson.com`**: yes (D3).
2. **Next.js 16 in the same scope**: yes (D4).
3. **Approval before each prod deploy**: yes (D8).

The owner wants this done as soon as possible because of P2.

---

## Implementation Log

### 2026-12-30: units A to F

- **Agent:** main conversation (Claude).
- **Branch:** `scope/chrisiveson-sst-upgrade`, local commits only. Nothing pushed or deployed.
- **A:** done. `ChrisIvesonPipeline`'s `Build` transition is disabled.
- **B, C:** lint, type check and build pass, and `/` is static. `pnpm audit --prod` reports nothing for `next`. It reports 6 advisories (2 high) in `domutils`, reached only through `@react-email/render`, which here renders our own fixed email template.
- **Contact form:** four cases run against a local production build with Google and Resend stubbed: success, failed reCAPTCHA, Resend error and missing secret. Each returned the right result, and the reCAPTCHA token was never logged. This covers Test 4 at the server action, not the toast in the browser.
- **Parity:** headless Chromium, local against live, at 1280 px and 390 px in both themes. Same sections, no broken images, no console errors. The timeline differs slightly because some text now wraps differently.
- **D, E, F:** `sst/` type-checks, and the scripts pass a syntax check. **Not run:** `sst diff` (needs the G0 secrets), the AWS and GitHub scripts, and the workflow.

**Differences from the plan**

- OpenNext is 4.3.1, not 3.9.16 (see 1.3).
- The deploy role also has an explicit deny on changing its own IAM role.
- `@react-email/components` and `@react-email/tailwind` are marked unsupported on npm. They work; replacing them is a follow-up.
- The old `chrisiveson-sst/` folder still exists on the owner's machine, holding only ignored files. It is hidden from git through `.git/info/exclude`.

**G0 step 1:** done. The new site key is in `sst/infra/stages.ts`; Google accepts it for the apex, `sit` and `localhost`. G0 steps 2 to 4 are outstanding.

### 2026-12-30: G0 and G1

- **G0:** done. Both secrets exist and are filled in. A real token for the new site key verified against each stored reCAPTCHA secret.
- **G1:** tag `sit-20261230-080545`, run 52708561637. **The first attempt failed** with a Lambda `ResourceConflictException` (409): SST made several permission changes to the new server function at once. It passed on re-running the failed job. It only arises when the function is first created, so **expect it might recur at G2**; the fix is `gh run rerun {id} --failed`.
- **Outage estimate for G3:** the successful deploy job took 1m47s and the failed first one 4m38s, which included creating the CloudFront distribution.
- **Settling time:** about 30 seconds after the deploy's cache invalidation, `/CV.pdf` returned one 503. 120 later requests all returned 200. The likely cause is CloudFront still spreading its settings (**unconfirmed**), so wait a few minutes after G3 before judging the site.

| Test | Result |
|---|---|
| 1 Tag deploys `sit` | Pass, after the re-run above. No approval prompt; `noindex` present |
| 2 Page parity | Pass at both widths and themes, apart from the timeline text wrapping. The CV PDF loads; `public/CV.pdf` is an empty file in the repo and on the old site too. One console message, `requestStorageAccess: Permission denied`, comes from Google's reCAPTCHA frame. Navigation links were not clicked |
| 3 Contact form | Success toast, and no secret, message or token in the server log. The email arrived in the owner's inbox within seconds (see below) |
| 4 Failure is reported | Passed at the server action (see the entry above); the toast itself was not checked in a browser |
| 5 Caching, runtime, drift | Pass. Second request is a CloudFront hit; all functions run `nodejs24.x`. `sst diff` lists only build output, which differs between a Mac and CI |

**Contact form delivery.** The first two test emails never arrived. The site was working: Resend had suppressed the destination address, and accepts messages to a suppressed address without returning an error. The owner made the address deliverable and removed the suppression, and the next test arrived. The old site used the same address, so earlier enquiries may have been lost. The site cannot detect this, so check delivery with a real message after G3 (Test 8).

### 2026-12-30: G2

- Tag `release-20261230-083133`, run 52712451845: passed first time, deploy job 3m51s. The approval gate held the job until the owner approved it.
- On the CloudFront address: page parity as on `sit`, no console errors, CV, image and caching work, analytics present, no `noindex`, 40 repeat requests all 200. The function uses the `prod` secret. v2 stayed untouched.
- Not testable until G3: the contact form (reCAPTCHA only accepts the real domains) and the `www` redirect.
- **G3 downtime estimate raised to 5 to 10 minutes**, because it also issues certificates and creates the redirect distribution.

### 2026-12-30: G3, domain switched

- Tag `release-20261230-085536`, run 52716107294. **Offline from 09:28 to 09:46 UTC (about 17 minutes)**: about 13 waiting for approval, 2 deploying, and 2 fixing the problem below.
- **First attempt failed.** It was approved before the v2 aliases were removed, so CloudFront refused with `CNAMEAlreadyExists`. The live site was unaffected.
- **The second attempt reported success but left the apex domain off the distribution.** SST had saved the refused change as if it had been applied, so it saw nothing to do, while still moving DNS. Fixed by setting the recorded alias and certificate on `E2C51WVP74KOVV` with `aws cloudfront update-distribution`. **Lesson: after a failed CloudFront update, compare the real distribution with SST's state before trusting a re-run.**
- `sst diff` still lists the certificate settings on that distribution, with the values AWS already has. The next prod deploy should clear it; check that it does.

| Test | Result |
|---|---|
| 6 Live domain | Pass. Valid certificate, 60 repeat requests all 200, analytics present, no `noindex`, no layout or image errors. Only the known reCAPTCHA console message |
| 7 `www` redirect | Pass against the new distribution: 301 to the apex, path kept, query string dropped. Public resolvers return the new address. The test Mac briefly cached a "not found" answer from the record swap |
| 8 Contact form | Pass. The message reached the owner's inbox within seconds |

The owner has agreed that all v2 and CDK tooling can go, including the account-wide items in H4a.

### 2026-12-31: G5 and H

- **G5:** approval moved to a GitHub issue, with the action pinned to a commit because it guards prod on a public repo. Two releases on 2026-12-30 expired unanswered and did not deploy. `release-20261231-081526` deployed after the owner replied `approve`, and cleared the leftover difference on the distribution. **`deny` is not tested yet.** Do not re-run releases older than `cb07cf2`: their workflow has no approval job.
- **The owner waived the 48-hour wait** in section 7. The new site had about 2,000 requests and no server errors in the first 22 hours; v2 had no recorded traffic.
- **H1 to H4a:** all three v2 stacks deleted, plus the pipeline webhook, artifacts bucket, old logs, the expired certificate, both `SSTBootstrap` stacks, and `CDKToolkit` with its image repository and bucket (131 GB of generated build files). DNS records were identical before and after.
- **H5:** `v2-aliases.sh` deleted. `create-stage-secrets.sh` no longer copies from the old secret.
- **Kept on purpose:** the role `root-stackname-sandpit-si-HelloWorldApiCloudWatchRo-…`. It looks like a v2 leftover, but **API Gateway uses it as its account-wide logging role** in eu-west-2. The us-east-1 setting names a similar role that was already missing before this work.
- **Test 9:** passed. All 17 enabled regions searched and no v2 stack, function or log group remains. The live site, `www`, `sit`, CV and contact form work, and so do the owner's other two sites.
- **Closed 2027-01-01:**
  - Old reCAPTCHA key: nothing to delete. Google now rejects it as an invalid site key, and it is in no active project that was checked.
  - `chrisivo-github-token`: no matching token is listed on the repository owner's GitHub account, and CloudTrail's 90 days show no reads except CloudFormation's during the v2 removal. The secret is scheduled for deletion on 2027-01-31 and can be restored until then. Whether the stored token still worked was not tested.

### 2026-12-31: independent review

A fresh agent reviewed units A to H against the code, GitHub and AWS: the site meets the plan. It did not retest the contact form, or rebuild.

- **Fixed:** all workflow actions pinned to commits, and the approval image to its digest; a malformed secret can no longer put a fragment of itself in the log; outside CI, `prod` now allows only `sst diff`; `.env*` ignored in every folder.
- **Open, owner to decide:**
  1. The approval lives only in the tagged commit's own workflow. Releasing a `master` commit older than `cb07cf2`, or re-running an old release, deploys prod unapproved.
  2. The deploy role can create and assume a more powerful `chrisiveson-*` role, and `sit`, which needs no approval, shares it.
- Test 6's note about `deploy` waiting on the environment, and the non-goal about keeping `CDKToolkit`, are superseded by G5 and H4a.

### 2026-12-31: the two open review points

- **Per-stage deploy roles.** `chrisiveson-github-deploy-sit` and `-prod` replace the shared role, which is deleted with its repository variable. Each may only touch its own stage's resources, and may only create roles that carry the boundary policy `chrisiveson-boundary-{stage}`. 29 simulated actions gave the intended results.
- **Prod's GitHub environment is now `production`**; `prod` is deleted. Workflows older than the approval job ask for `prod`, which no role trusts, so an old release or re-run can no longer reach AWS. This replaces the earlier warning about re-runs.
- **Approval window** raised from 60 minutes to 6 hours, after two pairs of releases expired unanswered.
- **First `sit` deploy failed**: deletes in the shared `sst-asset` bucket were missing, because CloudTrail does not log object calls. Fixed and re-run.
- **G5 finished.** `release-20261231-093838`: the owner replied `deny`; the approval failed and `deploy` was skipped. `release-20261231-093909`: `approve`; deployed. Afterwards the live site, `www`, images, CV and contact form all worked, with no errors in the server log.
- **Accepted limits:** someone with push access could still remove the approval job from a new release's workflow. Both stages can write this site's code archives in `sst-asset`.

### 2026-12-31: second review, of the deploy roles

The same independent reviewer confirmed the first review's findings are fixed and that neither role can raise its own access.

- **Fixed:** `sit` could pass, remap or clear the logs of prod's revalidation subscriber, whose name holds no stage. Each role is now limited to its own subscriber's exact name. 38 simulated actions gave the intended results, and a `sit` deploy passed afterwards.
- **Accepted limits,** all needing push access to the repository:
  - `sit` could replace a prod code archive in `sst-asset` between its upload and use, which would put its code in prod. Inferred, not tested.
  - Either role could tag an untagged certificate or distribution as its own and then delete it. AWS refuses to delete a certificate in use. All distributions are tagged.
  - Both roles can read the configuration of every CloudFront distribution in the account.
- Sections above that name `create-github-deploy-role.sh` or the `prod` environment are history; the log supersedes them.
