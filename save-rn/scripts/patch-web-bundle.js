const fs = require("node:fs");
const path = require("node:path");

const appBundleId = "com.wanderly.app";
const appClipBundleId = "com.wanderly.app.Clip";
const appStoreId = process.env.APPLE_APP_STORE_ID ?? "6769216556";
const smartBannerAppClipBundleId = process.env.APP_CLIP_BUNDLE_ID ?? appClipBundleId;
const associatedDomain = "sav-e-app.vercel.app";
const distRoot = path.join(__dirname, "..", "dist");
const distDir = path.join(__dirname, "..", "dist", "_expo", "static", "js", "web");
const publicDir = path.join(__dirname, "..", "public");
const importMetaReplacement = '({ env: { MODE: "production" } })';
const replacementValues = {
  "__SAVE_API_URL__": process.env.EXPO_PUBLIC_SAVE_API_URL ?? "",
  "__WANDERLY_API_URL__": process.env.EXPO_PUBLIC_WANDERLY_API_URL ?? "",
  "__SAVE_SHARE_BASE_URL__": process.env.EXPO_PUBLIC_SAVE_SHARE_BASE_URL ?? "",
  "__WANDERLY_SHARE_BASE_URL__": process.env.EXPO_PUBLIC_WANDERLY_SHARE_BASE_URL ?? "",
  "__SAVE_PRIVY_APP_ID__": process.env.EXPO_PUBLIC_PRIVY_APP_ID ?? "",
  "__SAVE_PRIVY_APP_CLIENT_ID__": process.env.EXPO_PUBLIC_PRIVY_APP_CLIENT_ID ?? "",
};
const publicEnvKeys = [
  "EXPO_PUBLIC_SAVE_API_URL",
  "EXPO_PUBLIC_WANDERLY_API_URL",
  "EXPO_PUBLIC_SAVE_SHARE_BASE_URL",
  "EXPO_PUBLIC_WANDERLY_SHARE_BASE_URL",
  "EXPO_PUBLIC_PRIVY_APP_ID",
  "EXPO_PUBLIC_PRIVY_APP_CLIENT_ID",
];

if (!fs.existsSync(distDir)) {
  process.exit(0);
}

copyPublicAssets();
writeShareRouteFallbacks();
writeAppClipSmartBanner();
writeAppleAppSiteAssociation();

for (const fileName of fs.readdirSync(distDir)) {
  if (!fileName.endsWith(".js")) continue;

  const filePath = path.join(distDir, fileName);
  let source = fs.readFileSync(filePath, "utf8");
  let changed = false;

  for (const [placeholder, value] of Object.entries(replacementValues)) {
    if (!source.includes(placeholder)) continue;
    source = source.replaceAll(placeholder, value);
    changed = true;
  }

  for (const key of publicEnvKeys) {
    if (!source.includes(`process.env.${key}`)) continue;
    source = source.replaceAll(`process.env.${key}`, JSON.stringify(process.env[key] ?? ""));
    changed = true;
  }

  if (source.includes("import.meta")) {
    source = source.replaceAll("import.meta", importMetaReplacement);
    changed = true;
  }

  if (changed) {
    fs.writeFileSync(filePath, source);
    console.log(`Patched web bundle ${fileName}`);
  }
}

function copyPublicAssets() {
  if (!fs.existsSync(publicDir) || !fs.existsSync(distRoot)) return;
  fs.cpSync(publicDir, distRoot, { recursive: true });
}

function writeShareRouteFallbacks() {
  const indexPath = path.join(distRoot, "index.html");
  if (!fs.existsSync(indexPath)) return;

  for (const route of ["p", "trip", "list", "r", "u", "my"]) {
    const routeDir = path.join(distRoot, route);
    fs.mkdirSync(routeDir, { recursive: true });
    fs.copyFileSync(indexPath, path.join(routeDir, "index.html"));
  }
}

function writeAppClipSmartBanner() {
  const bannerMeta = `<meta name="apple-itunes-app" content="app-id=${appStoreId}, app-clip-bundle-id=${smartBannerAppClipBundleId}, app-clip-display=card">`;
  const htmlPaths = [
    path.join(distRoot, "index.html"),
    ...["p", "trip", "list", "r", "u", "my"].map((route) => path.join(distRoot, route, "index.html")),
  ];
  for (const htmlPath of htmlPaths) {
    if (!fs.existsSync(htmlPath)) continue;
    let html = fs.readFileSync(htmlPath, "utf8");
    if (html.includes('name="apple-itunes-app"')) {
      html = html.replace(/<meta\s+name=["']apple-itunes-app["'][^>]*>/i, bannerMeta);
    } else if (/<\/head>/i.test(html)) {
      html = html.replace(/<\/head>/i, `    ${bannerMeta}\n  </head>`);
    } else {
      html = `${bannerMeta}\n${html}`;
    }
    fs.writeFileSync(htmlPath, html);
  }
  console.log("Wrote App Clip Smart App Banner meta on / and /p");
}

function writeAppleAppSiteAssociation() {
  const rawTeamId = process.env.APPLE_TEAM_ID;
  const teamId = normalizedAppleTeamId(rawTeamId);
  if (!fs.existsSync(distRoot)) return;

  const wellKnownDir = path.join(distRoot, ".well-known");
  fs.mkdirSync(wellKnownDir, { recursive: true });

  const wellKnownPath = path.join(wellKnownDir, "apple-app-site-association");
  const rootPath = path.join(distRoot, "apple-app-site-association");
  const publicWellKnownPath = path.join(
    publicDir,
    ".well-known",
    "apple-app-site-association",
  );

  if (teamId) {
    writeAssociationFiles(wellKnownPath, rootPath, buildEnabledAssociation(teamId));
    console.log(`Wrote apple-app-site-association for ${associatedDomain}`);
    return;
  }

  // copyPublicAssets already copied save-rn/public. Do not replace that live
  // AASA with an empty placeholder when APPLE_TEAM_ID is missing.
  if (fs.existsSync(wellKnownPath) || fs.existsSync(publicWellKnownPath)) {
    if (!fs.existsSync(wellKnownPath) && fs.existsSync(publicWellKnownPath)) {
      fs.copyFileSync(publicWellKnownPath, wellKnownPath);
    }
    if (!fs.existsSync(rootPath) && fs.existsSync(wellKnownPath)) {
      fs.copyFileSync(wellKnownPath, rootPath);
    }
    if (!rawTeamId) {
      console.warn("APPLE_TEAM_ID is not set; kept committed apple-app-site-association");
    }
    return;
  }

  writeAssociationFiles(wellKnownPath, rootPath, {
    applinks: { details: [] },
    appclips: { apps: [] },
  });
  if (!rawTeamId) {
    console.warn("APPLE_TEAM_ID is not set; wrote disabled apple-app-site-association placeholder");
  }
}

function writeAssociationFiles(wellKnownPath, rootPath, association) {
  const body = `${JSON.stringify(association, null, 2)}\n`;
  fs.writeFileSync(wellKnownPath, body);
  fs.writeFileSync(rootPath, body);
}

function normalizedAppleTeamId(value) {
  if (!value) return "";

  const teamId = value.trim().toUpperCase();
  if (/^[A-Z0-9]{10}$/.test(teamId)) {
    return teamId;
  }

  console.warn("APPLE_TEAM_ID is invalid; wrote disabled apple-app-site-association placeholder");
  return "";
}

function buildEnabledAssociation(teamId) {
  const appId = `${teamId}.${appBundleId}`;
  const appClipId = `${teamId}.${appClipBundleId}`;
  return {
    applinks: {
      details: [
        {
          appIDs: [appId],
          components: [
            {
              "/": "/p/*",
              comment: "SAV-E shared place preview links",
            },
            {
              "/": "/trip/*",
              comment: "SAV-E shared trip preview links",
            },
            {
              "/": "/trip",
              comment: "Legacy SAV-E shared trip query links",
            },
            {
              "/": "/list",
              comment: "SAV-E collaborative list preview links",
            },
            {
              "/": "/r/*",
              comment: "SAV-E referral code preview links",
            },
            {
              "/": "/u/*",
              comment: "SAV-E referral profile preview links",
            },
            {
              "/": "/my/*",
              comment: "Private My SAV-E token links",
            },
          ],
        },
      ],
    },
    appclips: {
      apps: [appClipId],
    },
  };
}
