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

    const isRelease =
      process.env.GITHUB_ACTIONS === "true" &&
      process.env.GITHUB_REF_NAME?.startsWith("release-");
    if ($app.stage === "prod" && $cli.command !== "diff" && !isRelease) {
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
    const { applyRoleBoundary } = await import("./infra/role-boundary");
    applyRoleBoundary();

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
