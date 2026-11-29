# GitHub / Azure DevOps integration

The current [Better Together pipeline guide](README.md) describes the supported
GitHub repository setup, Azure Boards linking, PR environments, lifecycle
webhook, status contexts, and validation commands.

The refresh from FastFood `main` at `63d0b71` replaces the original migration's
Azure Repos work-item/comment calls, missing universal-status template, and
nonfunctional close-trigger condition. Service CI incorporates the latest
security and image-delivery gates. GitHub retains CodeQL and Dependabot.
