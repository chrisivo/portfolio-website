// SST's Nextjs builder spreads the deployer's whole process.env into a command:local:Command, whose inputs are
// stored in plaintext in Pulumi state (base-ssr-site.ts buildApp). Keep only what `next build` needs.
const KEEP_EXACT = new Set([
  "PATH", "HOME", "USER", "SHELL", "TMPDIR", "LANG", "LC_ALL", "TERM", "CI", "SST", "NODE_ENV", "NODE_OPTIONS", "PNPM_HOME",
]);
const KEEP_PREFIXES = ["NEXT_PUBLIC_", "SST_RESOURCE_"];

export const scrubSiteBuildEnvironment = (siteEnvironmentKeys: string[]): void => {
  const keep = new Set([...KEEP_EXACT, ...siteEnvironmentKeys]);
  $util.runtime.registerStackTransformation((t) => {
    if (t.type !== "command:local:Command") {
      return undefined;
    }
    t.props.environment = $util.output(t.props.environment).apply((env: Record<string, string> | undefined) =>
      Object.fromEntries(
        Object.entries(env ?? {}).filter(([k]) => keep.has(k) || KEEP_PREFIXES.some((p) => k.startsWith(p))),
      ),
    );
    return { props: t.props, opts: t.opts };
  });
};
