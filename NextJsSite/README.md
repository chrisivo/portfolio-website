# chrisiveson.com

My portfolio site, forked from [ByteGrad's portfolio-website](https://github.com/ByteGrad/portfolio-website) ([video tutorial](https://youtu.be/sUKptmUVIBM)). Built with Next.js, React, Tailwind CSS, Framer Motion, React Email and Resend, and hosted on AWS with [SST](https://sst.dev).

## Running locally

1. `pnpm install`
2. Create `.env` with:
   - `SITE_SECRETS_ARN` and `SITE_SECRETS_REGION`: the AWS Secrets Manager secret used by the contact form
   - `NEXT_PUBLIC_RECAPTCHA_SITE_KEY`: a reCAPTCHA v3 site key that allows `localhost`
   - `NEXT_PUBLIC_GA_ID`: leave empty to send no analytics
3. `pnpm dev`

The contact form needs AWS credentials that can read the secret. The rest of the site works without them.

Infrastructure and deployment are described in [`CLAUDE.md`](../CLAUDE.md).
