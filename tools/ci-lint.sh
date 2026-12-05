#!/bin/bash
# WebBridgeKit CI Lint — runs all design system checks
# Exit 1 if any check fails

set -euo pipefail
cd "$(dirname "$0")/.."
PASS=0
FAIL=0

check() {
    local name="$1"
    local result
    result=$(eval "$2" 2>&1 || true)
    if [ -z "$result" ]; then
        echo "  PASS  $name"
        ((PASS++)) || true
    else
        echo "  FAIL  $name"
        echo "$result" | sed 's/^/         /'
        ((FAIL++)) || true
    fi
}

echo ""
echo "=== CI Design System Lint ==="
echo ""

# 1. Hardcoded colors
check "No hardcoded UIColor(red:)" \
    'rg "UIColor\s*\(\s*red\s*:" SuperApp/ --glob "*.swift" -l | grep -v ThemeTokens | grep -v ThemeManager || true'

# 2. System colors
check "No .systemBlue/Red/Gray" \
    'rg "\.systemBlue|\.systemRed|\.systemGray|\.systemGreen" SuperApp/ --glob "*.swift" -l || true'

# 3. WKColor
check "No WKColor (deprecated)" \
    'rg "WKColor" SuperApp/ --glob "*.swift" -l || true'

# 4. Old API
check "No ThemeColors.current" \
    'rg "ThemeColors\.current" SuperApp/ --glob "*.swift" -l || true'

check "No ThemeTypography.current" \
    'rg "ThemeTypography\.current" SuperApp/ --glob "*.swift" -l || true'

check "No ThemeSpacing.default" \
    'rg "ThemeSpacing\.default" SuperApp/ --glob "*.swift" -l || true'

# 5. Emoji in code (non-comment)
check "No UI emoji in Swift code" \
    'rg -n "[✅❌⚠️🔥🔒🚀🎨📦🔧🧪📊▶️📋🔐]" SuperApp/ --glob "*.swift" | grep -v "^\s*//" | grep -v "^\s*\*" || true'

# 6. .opencode tracked by git
check ".opencode not tracked in git" \
    'git ls-files .opencode/ 2>/dev/null || true'

# 7. Crash logs
check "No crash logs in simulator" \
    'APP_DATA=$(xcrun simctl get_app_container booted com.webbridgekit.superapp data 2>/dev/null); if [ -d "$APP_DATA/Documents/crash_logs" ]; then ls "$APP_DATA/Documents/crash_logs/"*.json 2>/dev/null; fi'

# 8. Token JSON parseable
check "design-tokens.json parseable" \
    'python3 -c "import json; json.load(open(\"docs/design-tokens.json\"))" 2>&1 || echo "FAIL"'

# 9. Deprecated ThemeBadge usage
check "No deprecated ThemeBadge init" \
    'rg "ThemeBadge\(" SuperApp/ --glob "*.swift" -l | grep -v "ThemeBadge.swift" | grep -v "ComponentCatalog" | grep -v "Showcase" || true'

# 10. Hardcoded monospacedSystemFont
check "No hardcoded monospacedSystemFont" \
    'rg "monospacedSystemFont" SuperApp/ --glob "*.swift" -l | grep -v ThemeTokens || true'

# 11. Hardcoded systemFont
check "No hardcoded UIFont.systemFont" \
    'rg "UIFont\.systemFont\(ofSize:" SuperApp/ --glob "*.swift" -l | grep -v ThemeTokens | grep -v ThemeManager | grep -v LucideIcon | grep -v LetterIcon | grep -v MarkFont | grep -v ManifestModels || true'

# 12. SF Symbol usage in feature code
check "No SF Symbols in feature code" \
    'rg "UIImage\(systemName:" SuperApp/ --glob "*.swift" -l | grep -v ThemeTokens | grep -v ThemeManager | grep -v LucideIcon | grep -v WBK || true'

# 13. Button minimum tap area (height < 40)
check "No buttons with height < 40pt" \
    'rg "height.*equalTo\(([2-3][0-9]|[0-9])\)" SuperApp/ --glob "*.swift" -n | grep -i "button\|tap\|click" || true'

# 14. Deliverable boundaries
echo ""
echo "=== Deliverable Boundaries ==="
if bash tools/verify-deliverable-boundaries.sh; then
    echo "  PASS  Deliverable boundaries"
    ((PASS++)) || true
else
    echo "  FAIL  Deliverable boundaries"
    ((FAIL++)) || true
fi

# 15. Design system lint (comprehensive)
echo ""
echo "=== Design System Lint (comprehensive) ==="
bash tools/design-lint.sh --ci
DESIGN_LINT_EXIT=$?
if [ "$DESIGN_LINT_EXIT" -ne 0 ]; then
    echo "  FAIL  Design system lint"
    ((FAIL++)) || true
else
    echo "  PASS  Design system lint"
    ((PASS++)) || true
fi

# 16. Fixture paths
echo ""
echo "=== Fixture Paths ==="
if bash tools/verify-fixture-paths.sh; then
    echo "  PASS  Fixture paths"
    ((PASS++)) || true
else
    echo "  FAIL  Fixture paths"
    ((FAIL++)) || true
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
