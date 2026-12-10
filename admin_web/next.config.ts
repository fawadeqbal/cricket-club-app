import type { NextConfig } from "next";

// Static export: served from GitHub Pages at /<repo>/admin/ (BASE_PATH), and
// talks to Supabase straight from the browser. Row-level security and the
// admin_* functions check that the signed-in person is a platform admin.
const nextConfig: NextConfig = {
  output: "export",
  basePath: process.env.BASE_PATH || "",
  trailingSlash: true,
  poweredByHeader: false,
  images: { unoptimized: true },
};

export default nextConfig;
