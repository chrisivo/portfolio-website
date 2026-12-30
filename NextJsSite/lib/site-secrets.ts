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
