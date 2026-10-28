# Permissions — agreed product requirements

Updated 28 October 2026. Agreed product requirements only. Implementation status and qualification limits live in [PERMISSIONS_IMPLEMENTATION.md](PERMISSIONS_IMPLEMENTATION.md).

- Companion serves everyday Mac users. Permission prompts identify resources: files, folders, applications and websites. Users need not understand or approve command prefixes such as `npm`.
- Within granted resource access, the agent can choose its commands and methods. A task in Scratch or a project can request access elsewhere, including Downloads or the home folder.
- Application and website grants are owned by Companion and remain separate from command-execution modes. Revoking an application's grant must prevent programmatic routes from bypassing that denial.
- An application grant covers its supported actions; initial permissions are resource-based rather than approvals for each action inside an allowed app.
- Browser permission is for a website, independent of which tab holds it. Granting one website does not grant unrelated websites.
- Initial resource scopes are this conversation and always. Persistent grants are manageable and revocable in Settings. Once-only grants can be omitted initially.
- A grant belongs to the conversation or the app, independently of the command's working directory. This-chat grants survive worker recreation and chat switching during one app launch; they expire when Companion quits. Always grants apply across chats and launches.
- Implement command/filesystem permissions and the shared approval interface first. Application and website enforcement follow separately.
- Files and folders distinguish read from read-and-edit access. Internal commands start without network access and may request it. This native network grant covers Internet and local network services; it is separate from website permissions.
- Keep the existing shared Scratch folder. Granted resource access constrains the paths a command can reach, rather than merely the directory where it starts.
- Approval requests appear through a notch event and in the conversation panel. The compact UI offers three decisions: Not now, This chat and Always. Layout adapts to available space.
- Denial feedback identifies the requested resources and distinguishes user refusal from expiry, cancellation, invalid requests, policy restrictions and technical failure. A user refusal is not permission to try another route to the same denied resource.
- Arbitrary direct AppleScript/JXA and equivalent unmanaged application-control routes are blocked initially. Any later scripting support must preserve resource grants through the managed computer-use boundary.
- macOS privacy permissions and Companion's resource grants remain separate requirements.
