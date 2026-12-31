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

  try {
    return JSON.parse(SecretString) as ISiteSecrets;
  } catch {
    // JSON.parse quotes part of its input in the error, and the caller logs error messages.
    throw new Error("Site secret is not valid JSON");
  }
};
