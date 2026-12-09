# Maps every scorable Capability-Matrix.md row ('Section|Item') to tenant evidence
# computed by 00-Assessment/New-ToolMatchReport.ps1 (Get-TenantEvidence).
#
# Weight rules (applied in order):
#   Exclude  = $true -> row never scored (status Excluded)
#   NoSignal = $true -> status Unknown (inventory does not collect it)
#   evidence Unknown -> status Unknown (collector skipped/failed/partial)
#   count 0          -> status NotUsed, weight 0
#   Fixed            -> weight Fixed (1 Normal, 2 High, 3 Critical)
#   otherwise        -> 1; >= High -> 2; >= Critical -> 3
# Thresholds are absolute counts and a heuristic; the page shows count and weight.
@{
    Rows = @{
        # ---- Identity
        'Identity|Cloud users'                   = @{ Evidence = 'cloudUsers';        Unit = 'cloud member users';      Fixed = 3 }
        'Identity|AD-synced (hybrid) users'      = @{ Evidence = 'syncedUsers';       Unit = 'AD-synced users';         High = 10;   Critical = 100 }
        'Identity|Guests'                        = @{ Evidence = 'guests';            Unit = 'guest users';             High = 25;   Critical = 250 }
        'Identity|Security groups'               = @{ Evidence = 'securityGroups';    Unit = 'security groups';         High = 10;   Critical = 100 }
        'Identity|M365 groups'                   = @{ Evidence = 'm365Groups';        Unit = 'Microsoft 365 groups';    High = 10;   Critical = 50 }
        'Identity|Distribution lists'            = @{ Evidence = 'distributionLists'; Unit = 'distribution lists';      High = 10;   Critical = 100 }
        'Identity|Devices (Entra/Intune)'        = @{ Evidence = 'devices';           Unit = 'Entra devices';           High = 25;   Critical = 250 }
        'Identity|Directory sync / coexistence'  = @{ Evidence = 'cloudUsers';        Unit = 'cloud member users';      High = 500;  Critical = 2000 }

        # ---- Exchange
        'Exchange|User mailboxes'                = @{ Evidence = 'userMailboxes';     Unit = 'user mailboxes';          Fixed = 3 }
        'Exchange|Shared mailboxes'              = @{ Evidence = 'sharedMailboxes';   Unit = 'shared mailboxes';        High = 10;   Critical = 50 }
        'Exchange|Room/equipment'                = @{ Evidence = 'resourceMailboxes'; Unit = 'room/equipment mailboxes'; High = 10;  Critical = 100 }
        'Exchange|In-place archive'              = @{ Evidence = 'archives';          Unit = 'archive mailboxes';       High = 10;   Critical = 100 }
        'Exchange|Auto-expanding archive'        = @{ Evidence = 'autoExpandingArchives'; Unit = 'auto-expanding/auxiliary archives'; Fixed = 3 }
        'Exchange|Public folders'                = @{ Evidence = 'publicFolderMailboxes'; Unit = 'public folder mailboxes'; Fixed = 2 }
        'Exchange|Mailbox rules'                 = @{ Evidence = 'userMailboxes';     Unit = 'user mailboxes';          Fixed = 1 }
        'Exchange|Folder/mailbox permissions'    = @{ Evidence = 'mailboxPermissions'; Unit = 'FullAccess/SendAs entries'; High = 50; Critical = 500 }
        'Exchange|Calendar incl. recurring/Teams links' = @{ Evidence = 'userMailboxes'; Unit = 'user mailboxes';       Fixed = 2 }
        'Exchange|Mailboxes on hold'             = @{ Evidence = 'mailboxesOnHold';   Unit = 'mailboxes on hold';       Fixed = 3 }
        'Exchange|Mail coexistence / forwarding' = @{ Evidence = 'userMailboxes';     Unit = 'user mailboxes';          Fixed = 1 }
        'Exchange|Incremental / delta'           = @{ Evidence = 'userMailboxes';     Unit = 'user mailboxes';          Fixed = 2 }

        # ---- OneDrive
        'OneDrive|Content'                       = @{ Evidence = 'oneDrives';         Unit = 'OneDrive accounts';       Fixed = 3 }
        'OneDrive|Versions'                      = @{ Evidence = 'oneDrives';         Unit = 'OneDrive accounts';       Fixed = 1 }
        'OneDrive|Sharing permissions'           = @{ Evidence = 'oneDrives';         Unit = 'OneDrive accounts';       Fixed = 2 }
        'OneDrive|Accounts on hold'              = @{ NoSignal = $true; Reason = 'OneDrive holds/retention scope is not collected per account' }
        'OneDrive|Incremental'                   = @{ Evidence = 'oneDrives';         Unit = 'OneDrive accounts';       Fixed = 2 }

        # ---- SharePoint
        'SharePoint|Sites'                       = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 3 }
        'SharePoint|Permissions (unique)'        = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 2 }
        'SharePoint|Versions'                    = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 1 }
        'SharePoint|Metadata / content types'    = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 1 }
        'SharePoint|Sensitivity labels'          = @{ NoSignal = $true; Reason = 'Sensitivity label usage is not collected' }
        'SharePoint|Retention labels'            = @{ NoSignal = $true; Reason = 'Retention label usage is not collected' }
        'SharePoint|Lists / libraries'           = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 2 }
        'SharePoint|Pages / web parts'           = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 1 }
        'SharePoint|Workflows'                   = @{ NoSignal = $true; Reason = 'SharePoint workflows are not collected' }
        'SharePoint|Incremental'                 = @{ Evidence = 'sites';             Unit = 'SharePoint sites';        Fixed = 2 }

        # ---- Teams
        'Teams|Team structure/settings'          = @{ Evidence = 'teams';             Unit = 'teams';                   Fixed = 3 }
        'Teams|Standard channels'                = @{ Evidence = 'standardChannels';  Unit = 'standard channels';       Fixed = 3 }
        'Teams|Private channels'                 = @{ Evidence = 'privateChannels';   Unit = 'private channels';        High = 5;    Critical = 25 }
        'Teams|Shared channels'                  = @{ Evidence = 'sharedChannels';    Unit = 'shared channels';         High = 5;    Critical = 25 }
        'Teams|Channel messages live vs archive' = @{ Evidence = 'channelMessages';   Unit = 'channel messages (180 days)'; High = 500; Critical = 5000 }
        'Teams|Reactions'                        = @{ Evidence = 'channelMessages';   Unit = 'channel messages (180 days)'; Fixed = 1 }
        'Teams|1:1 chats'                        = @{ Evidence = 'privateChatMessages'; Unit = 'private chat messages (180 days)'; High = 1000; Critical = 10000 }
        'Teams|Group chats'                      = @{ Evidence = 'privateChatMessages'; Unit = 'private chat messages (180 days)'; High = 1000; Critical = 10000 }
        'Teams|Meeting chats'                    = @{ Evidence = 'meetings';          Unit = 'meetings (180 days)';     High = 200;  Critical = 2000 }
        'Teams|Tabs'                             = @{ Evidence = 'teams';             Unit = 'teams';                   Fixed = 1 }
        'Teams|Apps'                             = @{ Evidence = 'teamsCustomApps';   Unit = 'custom Teams apps';       High = 3;    Critical = 20 }
        'Teams|Planner'                          = @{ Evidence = 'plannerPlans';      Unit = 'Planner plans';           High = 10;   Critical = 100 }
        'Teams|OneNote'                          = @{ NoSignal = $true; Reason = 'OneNote notebooks are not collected' }
        'Teams|Teams meetings'                   = @{ Evidence = 'meetings';          Unit = 'meetings (180 days)';     High = 200;  Critical = 2000 }
        'Teams|Planner Premium'                  = @{ NoSignal = $true; Reason = 'Planner Premium (project) plans are not collected' }
        'Teams|Teams for Education'              = @{ Evidence = 'educationLicenses'; Unit = 'consumed EDU licenses';   Fixed = 3 }

        # ---- Other workloads
        'Other workloads|Power Apps'             = @{ Evidence = 'powerApps';         Unit = 'Power Apps';              High = 5;    Critical = 50 }
        'Other workloads|Power Automate'         = @{ Evidence = 'flows';             Unit = 'Power Automate flows';    High = 10;   Critical = 100 }
        'Other workloads|Power BI'               = @{ Evidence = 'powerBiWorkspaces'; Unit = 'Power BI workspaces';     High = 5;    Critical = 25 }
        'Other workloads|Viva Engage'            = @{ Evidence = 'vivaEngagePosts';   Unit = 'Viva Engage posts';       High = 50;   Critical = 500 }
        'Other workloads|Forms'                  = @{ NoSignal = $true; Reason = 'Microsoft Forms usage is not collected' }
        'Other workloads|Bookings'               = @{ Evidence = 'bookingsMailboxes'; Unit = 'Bookings mailboxes';      Fixed = 2 }
        'Other workloads|Intune policies'        = @{ Evidence = 'intunePolicies';    Unit = 'Intune policies';         High = 10;   Critical = 50 }
        'Other workloads|Google Workspace source' = @{ Exclude = $true; Reason = 'Source tenant is Microsoft 365' }
        'Other workloads|Reporting'              = @{ Evidence = 'userMailboxes';     Unit = 'user mailboxes';          Fixed = 1 }
    }

    # Fidelity rows (Coverage-Ranking.md criterion numbers) pre-selected when the
    # evidence count is > 0.
    Fidelity = @{
        channelMessages     = @(1, 2, 3, 4, 5, 6)
        privateChatMessages = @(7, 8, 9, 10, 11, 12, 13)
        plannerPlans        = @(14)
        flows               = @(15)
        powerBiWorkspaces   = @(16)
    }
}
