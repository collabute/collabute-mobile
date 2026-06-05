import type { CandidateMatch, MatcherPlugin } from "deepsec/config";

function lineMatches(slug: string, content: string, patterns: Array<[RegExp, string]>): CandidateMatch[] {
  const lines = content.split("\n");
  const matches: CandidateMatch[] = [];

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const hit = patterns.find(([regex]) => regex.test(line));
    if (!hit) continue;

    const start = Math.max(0, i - 2);
    const end = Math.min(lines.length, i + 4);
    matches.push({
      vulnSlug: slug,
      lineNumbers: [i + 1],
      snippet: lines.slice(start, end).join("\n"),
      matchedPattern: hit[1],
    });
  }

  return matches;
}

export const swiftSensitiveSurface: MatcherPlugin = {
  slug: "swift-sensitive-surface",
  description: "Collabute iOS auth, network, realtime, logging, storage, and deep-link security surfaces",
  noiseTier: "normal",
  filePatterns: ["App/**/*.swift", "Packages/**/*.swift"],
  match(content, filePath): CandidateMatch[] {
    if (/\/Tests?\//.test(filePath) || /\.generated\.swift$/.test(filePath)) return [];

    return lineMatches("swift-sensitive-surface", content, [
      [/\bASWebAuthenticationSession\b/, "web authentication session"],
      [/\bonOpenURL\b|\bhandleCallback\s*\(/, "deep-link or OAuth callback handler"],
      [/\bURLSession\b|\bURLRequest\b|\bAPIClient\b/, "HTTP client or request construction"],
      [/\bSocketManager\b|\bconnect\s*\(\s*withPayload:/, "Socket.IO connection or auth payload"],
      [/\bKeychain\b|\bSecItem(?:Add|Update|CopyMatching|Delete)\b/, "Keychain token storage"],
      [/\bUserDefaults\b/, "UserDefaults persistence"],
      [/\bLogger\b|\bprint\s*\(|\bNSLog\s*\(/, "application logging"],
      [/\bUNUserNotificationCenter\b|\btapTarget\b|\bopenURL\b/, "push notification or navigation target"],
    ]);
  },
};
