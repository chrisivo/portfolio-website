import nextVitals from "eslint-config-next/core-web-vitals";

const config = [
  ...nextVitals,
  { rules: { "react/no-unescaped-entities": "off" } },
  { ignores: [".next/**", ".open-next/**", "next-env.d.ts"] },
];

export default config;
