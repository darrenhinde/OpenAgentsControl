#!/usr/bin/env bash

set -e

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TEST_DIR="/tmp/opencode-e2e-test-$$"
PASSED=0
FAILED=0

pass() {
    echo -e "${GREEN}✓${NC} $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo -e "${RED}✗${NC} $1"
    FAILED=$((FAILED + 1))
}

warn() {
    echo -e "${YELLOW}⚠${NC} $1"
}

setup() {
    rm -rf "$TEST_DIR"
    mkdir -p "$TEST_DIR"
}

# shellcheck disable=SC2329
cleanup() {
    rm -rf "$TEST_DIR"
}

trap cleanup EXIT

print_header() {
    echo -e "${CYAN}${BOLD}"
    echo "╔════════════════════════════════════════════════════════════════╗"
    echo "║           End-to-End Installation Test Suite                  ║"
    echo "╚════════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

test_essential_profile() {
    echo -e "\n${BOLD}Test: Essential Profile Installation${NC}"
    
    local install_dir="$TEST_DIR/essential/.opencode"
    
    bash "$REPO_ROOT/install.sh" essential --install-dir="$install_dir" > "$TEST_DIR/essential.log" 2>&1
    
    local expected_files=(
        "agent/OpenAgent.md"
        "agent/TaskManager.md"
        "agent/DocWriter.md"
        "command/context.md"
        "command/clean.md"
        "config/agent-metadata.json"
        "context/core/essential-patterns.md"
        "context/project/project-context.md"
    )
    
    local missing=0
    for file in "${expected_files[@]}"; do
        if [ -f "$install_dir/$file" ]; then
            pass "Found: $file"
        else
            fail "Missing: $file"
            missing=$((missing + 1))
        fi
    done
    
    if [ $missing -eq 0 ]; then
        pass "Essential profile: all expected files present"
    fi
}

test_developer_profile() {
    echo -e "\n${BOLD}Test: Developer Profile Installation${NC}"
    
    local install_dir="$TEST_DIR/developer/.opencode"
    
    bash "$REPO_ROOT/install.sh" developer --install-dir="$install_dir" > "$TEST_DIR/developer.log" 2>&1
    
    local expected_files=(
        "agent/OpenAgent.md"
        "agent/OpenCoder.md"
        "agent/TestEngineer.md"
        "agent/CodeReviewer.md"
        "agent/BuildAgent.md"
        "command/commit.md"
        "command/test.md"
        "config/agent-metadata.json"
        "context/core/standards/code.md"
    )
    
    local found=0
    for file in "${expected_files[@]}"; do
        if [ -f "$install_dir/$file" ]; then
            found=$((found + 1))
        fi
    done
    
    if [ $found -ge 6 ]; then
        pass "Developer profile: $found/${#expected_files[@]} key files present"
    else
        fail "Developer profile: only $found/${#expected_files[@]} key files found"
    fi
}

test_agent_metadata_installed() {
    echo -e "\n${BOLD}Test: Agent Metadata Config Installation${NC}"

    local install_dir="$TEST_DIR/metadata-test/.opencode"

    bash "$REPO_ROOT/install.sh" developer --install-dir="$install_dir" > "$TEST_DIR/metadata.log" 2>&1

    local metadata_file="$install_dir/config/agent-metadata.json"

    if [ -f "$metadata_file" ]; then
        pass "Installed agent metadata config"
    else
        fail "Missing agent metadata config"
        return
    fi

    if command -v jq &> /dev/null && jq -e '.agents.openagent.name == "OpenAgent"' "$metadata_file" > /dev/null; then
        pass "Agent metadata file contains expected agent entries"
    else
        fail "Agent metadata file missing expected OpenAgent entry"
    fi
}

test_custom_install_dir() {
    echo -e "\n${BOLD}Test: Custom Installation Directory${NC}"
    
    local custom_dir="$TEST_DIR/custom-location/my-agents"
    
    bash "$REPO_ROOT/install.sh" essential --install-dir="$custom_dir" > "$TEST_DIR/custom.log" 2>&1
    
    if [ -d "$custom_dir" ]; then
        pass "Custom directory created: $custom_dir"
    else
        fail "Custom directory not created"
    fi
    
    if [ -f "$custom_dir/agent/OpenAgent.md" ]; then
        pass "Files installed to custom location"
    else
        fail "Files not found in custom location"
    fi
}

test_skip_existing_files() {
    echo -e "\n${BOLD}Test: Skip Existing Files Strategy${NC}"

    local install_dir="$TEST_DIR/skip-test/.opencode"
    mkdir -p "$install_dir/agent/core" "$install_dir/agent/subagents/core"

    # Legacy nested layout: the installer migrates it to the flat agent path
    # and then skips the existing file (non-interactive skip strategy).
    echo "CUSTOM CONTENT - DO NOT OVERWRITE" > "$install_dir/agent/core/openagent.md"
    # Both layouts present: the flat file wins and the stale nested duplicate is removed.
    echo "STALE LEGACY TASKMANAGER" > "$install_dir/agent/subagents/core/task-manager.md"
    echo "FLAT TASKMANAGER WINS" > "$install_dir/agent/TaskManager.md"

    bash "$REPO_ROOT/install.sh" essential --install-dir="$install_dir" > "$TEST_DIR/skip.log" 2>&1

    local content
    content=$(cat "$install_dir/agent/OpenAgent.md" 2>/dev/null || echo "")

    if [[ "$content" == "CUSTOM CONTENT - DO NOT OVERWRITE" ]]; then
        pass "Existing file preserved (skip strategy working)"
    else
        fail "Existing file was overwritten"
    fi

    if [ ! -f "$install_dir/agent/core/openagent.md" ]; then
        pass "Legacy nested agent file migrated to flat agent/OpenAgent.md"
    else
        fail "Legacy nested agent file still present after migration"
    fi

    local flat_task
    flat_task=$(cat "$install_dir/agent/TaskManager.md" 2>/dev/null || echo "")
    if [[ "$flat_task" == "FLAT TASKMANAGER WINS" ]] && [ ! -f "$install_dir/agent/subagents/core/task-manager.md" ]; then
        pass "Existing flat agent kept and stale nested duplicate removed"
    else
        fail "Duplicate legacy agent file was not de-duplicated"
    fi
}

test_flat_agent_names_match_frontmatter() {
    echo -e "\n${BOLD}Test: Flat Agent File Names Match Frontmatter Names${NC}"

    local install_dir="$TEST_DIR/structure-test/.opencode"
    local checked=0

    for agent_file in "$install_dir/agent"/*.md; do
        [ -f "$agent_file" ] || continue
        local file_name
        file_name=$(basename "$agent_file" .md)
        local frontmatter_name
        frontmatter_name=$(awk 'BEGIN{n=0} /^---$/{n++; next} n==1 && /^name:/{sub(/^name:[[:space:]]*/, ""); gsub(/^"|"$/, ""); print; exit}' "$agent_file")
        if [ "$file_name" = "$frontmatter_name" ]; then
            checked=$((checked + 1))
        else
            fail "Agent file '$file_name.md' does not match frontmatter name '$frontmatter_name'"
        fi
    done

    if [ "$checked" -gt 0 ]; then
        pass "All $checked flat agent file names match their frontmatter name"
    else
        fail "No flat agent files found to verify"
    fi
}

test_update_flat_agent_mapping() {
    echo -e "\n${BOLD}Test: update.sh Migrates and Updates Flat Agent Files${NC}"

    local install_dir="$TEST_DIR/update-test/.opencode"
    mkdir -p "$install_dir/agent/core" "$install_dir/agent/subagents/utils"
    echo "OLD OPENAGENT" > "$install_dir/agent/core/openagent.md"
    echo "OLD IMAGE SPECIALIST" > "$install_dir/agent/subagents/utils/image-specialist.md"

    # Local fixture repo: registry maps display names back to source paths
    local fixture_repo="$TEST_DIR/update-repo"
    mkdir -p "$fixture_repo/.opencode/agent/core" "$fixture_repo/.opencode/agent/subagents/utils"
    cat > "$fixture_repo/registry.json" <<'JSON'
{
  "components": {
    "agents": [
      {"id": "openagent", "name": "OpenAgent", "path": ".opencode/agent/core/openagent.md"}
    ],
    "subagents": [
      {"id": "image-specialist", "name": "Image Specialist", "path": ".opencode/agent/subagents/utils/image-specialist.md"}
    ]
  }
}
JSON
    echo "UPDATED OPENAGENT" > "$fixture_repo/.opencode/agent/core/openagent.md"
    echo "UPDATED IMAGE SPECIALIST" > "$fixture_repo/.opencode/agent/subagents/utils/image-specialist.md"

    REGISTRY_URL="file://$fixture_repo/registry.json" REPO_URL="file://$fixture_repo" \
        bash "$REPO_ROOT/update.sh" --install-dir "$install_dir" > "$TEST_DIR/update.log" 2>&1

    if [ -f "$install_dir/agent/OpenAgent.md" ] && [ ! -f "$install_dir/agent/core/openagent.md" ]; then
        pass "update.sh migrated legacy nested agent to flat path"
    else
        fail "update.sh did not migrate legacy nested agent"
    fi

    if [ -f "$install_dir/agent/Image Specialist.md" ]; then
        pass "update.sh migrated agent name containing a space"
    else
        fail "update.sh did not migrate space-containing agent name"
    fi

    if grep -q "UPDATED OPENAGENT" "$install_dir/agent/OpenAgent.md" 2>/dev/null \
        && grep -q "UPDATED IMAGE SPECIALIST" "$install_dir/agent/Image Specialist.md" 2>/dev/null; then
        pass "update.sh resolved flat agent files back to registry source paths"
    else
        fail "update.sh did not update flat agent files from registry source paths"
    fi
}

test_file_content_validity() {
    echo -e "\n${BOLD}Test: File Content Validity${NC}"
    
    local install_dir="$TEST_DIR/content-test/.opencode"
    
    bash "$REPO_ROOT/install.sh" essential --install-dir="$install_dir" > "$TEST_DIR/content.log" 2>&1
    
    local agent_file="$install_dir/agent/OpenAgent.md"

    if [ -f "$agent_file" ]; then
        if grep -q "OpenAgent\|openagent" "$agent_file"; then
            pass "Agent file contains expected content"
        else
            fail "Agent file appears empty or corrupted"
        fi
        
        local size
        size=$(wc -c < "$agent_file")
        if [ "$size" -gt 100 ]; then
            pass "Agent file has substantial content ($size bytes)"
        else
            fail "Agent file too small ($size bytes)"
        fi
    else
        fail "Agent file not found"
    fi
}

test_directory_structure() {
    echo -e "\n${BOLD}Test: Directory Structure${NC}"
    
    local install_dir="$TEST_DIR/structure-test/.opencode"
    
    bash "$REPO_ROOT/install.sh" developer --install-dir="$install_dir" > "$TEST_DIR/structure.log" 2>&1
    
    local expected_dirs=(
        "agent"
        "command"
        "context"
        "context/core"
    )

    for dir in "${expected_dirs[@]}"; do
        if [ -d "$install_dir/$dir" ]; then
            pass "Directory exists: $dir"
        else
            fail "Missing directory: $dir"
        fi
    done

    # OpenCode v2 derives agent names from the markdown path, so agent files
    # must be flat (agent/<AgentName>.md) with no nested category folders.
    local nested_agents
    nested_agents=$(find "$install_dir/agent" -mindepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
    if [ "$nested_agents" -eq 0 ]; then
        pass "Agents installed flat under agent/ (no nested directories)"
    else
        fail "Found $nested_agents nested directory(ies) under agent/"
    fi
}

test_registry_consistency() {
    echo -e "\n${BOLD}Test: Registry Consistency${NC}"
    
    if [ -f "$REPO_ROOT/registry.json" ]; then
        if command -v jq &> /dev/null; then
            local agent_count
            agent_count=$(jq '.components.agents | length' "$REPO_ROOT/registry.json")
            
            if [ "$agent_count" -gt 0 ]; then
                pass "Registry has $agent_count agents defined"
            else
                fail "Registry has no agents"
            fi
            
            local profile_count
            profile_count=$(jq '.profiles | keys | length' "$REPO_ROOT/registry.json")
            
            if [ "$profile_count" -ge 4 ]; then
                pass "Registry has $profile_count profiles"
            else
                fail "Registry missing profiles (found $profile_count)"
            fi
        else
            warn "jq not installed, skipping JSON validation"
        fi
    else
        fail "registry.json not found"
    fi
}

test_help_and_list() {
    echo -e "\n${BOLD}Test: Help and List Commands${NC}"
    
    if bash "$REPO_ROOT/install.sh" --help 2>&1 | grep -q "Usage:"; then
        pass "Help command works"
    else
        fail "Help command failed"
    fi
    
    if bash "$REPO_ROOT/install.sh" list 2>&1 | grep "Available Components\|Agents" > /dev/null; then
        pass "List command works"
    else
        fail "List command failed"
    fi
}

main() {
    print_header
    
    echo "Repository: $REPO_ROOT"
    echo "Test directory: $TEST_DIR"
    echo ""
    
    setup
    
    test_help_and_list
    test_essential_profile
    test_developer_profile
    test_agent_metadata_installed
    test_custom_install_dir
    test_skip_existing_files
    test_file_content_validity
    test_directory_structure
    test_flat_agent_names_match_frontmatter
    test_update_flat_agent_mapping
    test_registry_consistency
    
    echo ""
    echo -e "${BOLD}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${BOLD}E2E Test Summary${NC}"
    echo -e "  ${GREEN}Passed: $PASSED${NC}"
    echo -e "  ${RED}Failed: $FAILED${NC}"
    echo -e "${BOLD}═══════════════════════════════════════════════════════════════${NC}"
    
    if [ $FAILED -gt 0 ]; then
        echo -e "\n${RED}Some tests failed!${NC}"
        exit 1
    else
        echo -e "\n${GREEN}All E2E tests passed!${NC}"
        exit 0
    fi
}

main "$@"
