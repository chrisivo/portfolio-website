/** @type {import('next').NextConfig} */
const nextConfig = {
  output: "standalone",
  // OpenNext resolves paths from the folder holding pnpm-lock.yaml, which is this one.
  outputFileTracingRoot: __dirname,
  // Next 16 only serves the qualities listed here; intro.tsx and project.tsx use 95.
  images: { qualities: [75, 95] },
};

module.exports = nextConfig;
