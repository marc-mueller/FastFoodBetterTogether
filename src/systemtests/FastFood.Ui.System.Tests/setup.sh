#!/bin/bash

# FastFood UI System Tests - Playwright Setup Script (Linux/macOS)
# This script installs Playwright browsers and dependencies

echo -e "\033[36mFastFood UI System Tests - Playwright Setup\033[0m"
echo -e "\033[36m============================================\033[0m"
echo ""

# Check if .NET is installed
echo -e "\033[33mChecking .NET installation...\033[0m"
dotnetVersion=$(dotnet --version 2>&1)
if [ $? -ne 0 ]; then
    echo -e "\033[31mERROR: .NET SDK not found. Please install .NET SDK 11.0.100 (see global.json).\033[0m"
    exit 1
fi
echo -e "\033[32m✓ .NET version: $dotnetVersion\033[0m"
echo ""

# Build the project
echo -e "\033[33mBuilding test project...\033[0m"
dotnet build
if [ $? -ne 0 ]; then
    echo -e "\033[31mERROR: Build failed.\033[0m"
    exit 1
fi
echo -e "\033[32m✓ Build successful\033[0m"
echo ""

# Install Playwright browsers
echo -e "\033[33mInstalling Playwright browsers...\033[0m"

# Check if pwsh (PowerShell Core) is available
if command -v pwsh &> /dev/null; then
    echo -e "\033[36mUsing PowerShell Core to run playwright.ps1...\033[0m"
    pwsh bin/Debug/net11.0/playwright.ps1 install chromium
    if [ $? -ne 0 ]; then
        echo -e "\033[31mERROR: Failed to install Playwright browsers.\033[0m"
        exit 1
    fi
    echo -e "\033[32m✓ Playwright browsers installed\033[0m"
else
    echo -e "\033[31mERROR: PowerShell (pwsh) is required to install the browsers matching this project's Playwright package.\033[0m"
    echo -e "\033[33mInstall PowerShell, then rerun this setup script.\033[0m"
    exit 1
fi

echo ""
echo -e "\033[36m============================================\033[0m"
echo -e "\033[32mSetup complete!\033[0m"
echo ""
echo -e "\033[33mNext steps:\033[0m"
echo -e "\033[37m1. Start the FastFood application (docker compose up)\033[0m"
echo -e "\033[37m2. Verify URLs are accessible:\033[0m"
echo -e "\033[90m   - https://pos.localtest.me/\033[0m"
echo -e "\033[90m   - https://kitchen.localtest.me/\033[0m"
echo -e "\033[90m   - https://orderstatus.localtest.me/\033[0m"
echo -e "\033[37m3. Run tests: dotnet test\033[0m"
echo ""
