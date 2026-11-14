import type { CandidateMatch, MatcherPlugin } from "deepsec/config";

export const swiftUrlPathControls: MatcherPlugin = {
  slug: "swift-url-path-controls",
  description: "Collabute iOS URL/path construction and callback allow-list controls",
  noiseTier: "normal",
  filePatterns: ["App/**/*.swift", "Packages/**/*.swift", "Config/*.xcconfig", "project.yml"],
  match(content, filePath): CandidateMatch[] {
    if (/\/Tests?\//.test(filePath) || /\.generated\.swift$/.test(filePath)) return [];

    const lines = content.split("\n");
    const matches: CandidateMatch[] = [];
    const patterns: Array<[RegExp, string]> = [
      [/\/api\/[^"'\n]*\\\(/, "interpolated API path segment"],
      [/\bvalidatePathId\s*\(/, "path-id validation control"],
      [/\bURL\s*\(\s*string:/, "string-to-URL construction"],
      [/\bappendingPathComponent\s*\(/, "URL path construction"],
      [/\bscheme\s*==|\bhost\s*==|\bpath\s*==|CFBundleURLSchemes/, "URL callback allow-list control"],
      [/COLLABUTE_(?:API|WS)_URL|https?:\/\$|\bwss?:/, "backend endpoint configuration"],
    ];

    for (let i = 0; i < lines.length; i++) {
      const hit = patterns.find(([regex]) => regex.test(lines[i]));
      if (!hit) continue;
      const start = Math.max(0, i - 2);
      const end = Math.min(lines.length, i + 4);
      matches.push({
        vulnSlug: "swift-url-path-controls",
        lineNumbers: [i + 1],
        snippet: lines.slice(start, end).join("\n"),
        matchedPattern: hit[1],
      });
    }

    return matches;
  },
};
