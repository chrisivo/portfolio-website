// chrisiveson.com. Created by hand and never managed by SST, so `sst remove` cannot delete it.
const HOSTED_ZONE_ID = "Z023649619AR106WK3FB4";

export interface StageConfig {
  domain: string | null; // null: no custom domain, CloudFront URL only
  redirects: string[];
  recaptchaSiteKey: string; // public
  gaId: string; // public; "" sends nothing
  noindex: boolean;
}

const RECAPTCHA_SITE_KEY = "6LcpP1QuAAAAAA2Hxsh54VbuWbI-8IhlqgUN4VGb";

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
