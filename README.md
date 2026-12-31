# EBRAINS Services Toolbox for MATLAB

[![Version Number](https://img.shields.io/github/v/release/ehennestad/EBRAINS-MATLAB?label=version)](https://github.com/ehennestad/EBRAINS-MATLAB/releases/latest)
[![View EBRAINS Services Toolbox on File Exchange](https://www.mathworks.com/matlabcentral/images/matlab-file-exchange.svg)](https://se.mathworks.com/matlabcentral/fileexchange/182284-ebrains-services-toolbox)
[![Run tests](https://github.com/ehennestad/EBRAINS-MATLAB/actions/workflows/test-code.yml/badge.svg)](https://github.com/ehennestad/EBRAINS-MATLAB/actions/workflows/test-code.yml)
[![codecov](https://codecov.io/gh/ehennestad/EBRAINS-MATLAB/graph/badge.svg?token=H8GE1A76YI)](https://codecov.io/gh/ehennestad/EBRAINS-MATLAB)
[![MATLAB Code Issues](.github/badges/code_issues.svg)](https://github.com/ehennestad/EBRAINS-MATLAB/security/code-scanning)
[![Run Codespell](https://github.com/ehennestad/EBRAINS-MATLAB/actions/workflows/run-codespell.yml/badge.svg)](https://github.com/ehennestad/EBRAINS-MATLAB/actions/workflows/run-codespell.yml)
[![Maintenance](https://img.shields.io/badge/Maintained%3F-yes-green.svg)](https://gitHub.com/ehennestad/EBRAINS-MATLAB/graphs/commit-activity)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="/resources/images/toolbox_banner_dark.gif">
  <source media="(prefers-color-scheme: light)" srcset="/resources/images/toolbox_banner_light.gif">
  <img alt="EBRAINS Services Toolbox for MATLAB" src="/resources/images/toolbox_banner_light.gif" width="100%">
</picture>

[![Self-assessed TRL 5 · Self-assessed · 2026-12](https://forms.ebrains.eu/api/v1/trl/public/services/ebrains-matlab/badge.svg?theme=light)](https://ready.ebrains.eu/public/services/ebrains-matlab)

Lightweight MATLAB helpers and API clients for working with EBRAINS services: authentication, Data Proxy buckets, the Knowledge Graph (KG), the Collaboratory, and Identity Management (IDM).

## Features
- Authenticate to EBRAINS using the **device flow** or the **client credentials flow**
- Create and delete Data Proxy buckets and compute their sizes; list, upload, download, rename, and delete their objects
- Sync a local folder to a bucket, or a bucket to a local folder, sending only new and changed files
- Read, create, update, release, and delete Knowledge Graph instances, and run dynamic queries
- Search and create collabs, and add users to their teams, through the Collaboratory API
- List your teams, list the users, units and groups of a collab and their roles, and add users to its team, through the Identity Management API

## Requirements
- MATLAB R2022b or newer. The virtual bucket browser (`ebrains.bucket.app.VirtualBucketBrowser`) needs R2023a or newer; the functions work on R2022b.
- An EBRAINS account and internet access

## Installation
Download the `.mltbx` file from the [latest release](https://github.com/ehennestad/EBRAINS-MATLAB/releases/latest) and open it in MATLAB, or install the toolbox from the [Add-On Explorer](https://se.mathworks.com/matlabcentral/fileexchange/182284-ebrains-services-toolbox).

To use the source directly, clone the repo and add `src/` to your MATLAB path:

```matlab
addpath(genpath(fullfile(pwd, "src")))
savepath  % optional
```

## Quick start

### 1) Log in
```matlab
ebrains.login()
```
This opens a browser window that redirects to the EBRAINS login page. Scripts and CI jobs can use the client credentials flow instead. Read the secret from an environment variable of your choice rather than typing it in: MATLAB keeps what is typed in the Command Window in its command history.

```matlab
ebrains.login(OAuthFlow="ClientCredentialsFlow", ...
    OIDCClientID="my-client", OIDCClientSecret=getenv("EBRAINS_CLIENT_SECRET"))
```
`ebrains.logout()` removes the tokens held in the MATLAB session.

`ebrains.getTokenInfo()` returns the claims of the access token as a struct, which shows the account you are logged in as. `ebrains.copyToken()` copies the access token to the clipboard for use outside MATLAB, for example in the `Authorization` header of a request sent from a terminal.

> [!TIP]
> You can also provide an access token via the environment variable `EBRAINS_TOKEN`. See [Running without a display](#running-without-a-display) for how it is used.

### 2) Work with Data Proxy buckets
List objects and compute the total size of a bucket:
```matlab
objects = ebrains.bucket.listBucketObjects("my-bucket", Verbose=true);
bytes = ebrains.bucket.getBucketSize("my-bucket");
fprintf("Objects: %d, Size: %.2f GB\n", numel(objects), double(bytes)/1e9);
```

Upload, download, and delete files:
```matlab
ebrains.bucket.uploadFile("my-bucket", "results/summary.csv", "summary.csv");
ebrains.bucket.downloadFile("my-bucket", "results/summary.csv", "summary_copy.csv");
ebrains.bucket.deleteObject("my-bucket", "results/summary.csv");
```

Sync a whole folder, the way rsync does: only new and changed files are sent, so a sync that is interrupted picks up where it stopped when run again. `Delete=true` also deletes what the source does not have, which makes the target an exact mirror, and `DryRun=true` shows the plan without changing anything:
```matlab
% Make the "results" folder of the bucket match the local folder
ebrains.bucket.sync.toBucket("results", "my-bucket", Prefix="results", Delete=true, DryRun=true);
ebrains.bucket.sync.toBucket("results", "my-bucket", Prefix="results", Delete=true);

% Make a local folder match the bucket
actions = ebrains.bucket.sync.fromBucket("my-bucket", "data", Exclude=["*.tmp", ".git"]);
```

A virtual bucket is a local folder that stands for a bucket, with an empty placeholder for each file that is online only. The browser opens on the list of your virtual buckets, where a bucket can be given a label in place of its name and pinned to the top, and makes a new one from a bucket name alone once a root folder is set:
```matlab
ebrains.bucket.setVirtualBucketRoot("~/EBRAINS buckets");
ebrains.bucket.app.VirtualBucketBrowser();                 % the list of virtual buckets
ebrains.bucket.app.VirtualBucketBrowser("temp_data");      % one virtual bucket
rows = ebrains.bucket.listVirtualBuckets();                % the list as a table
```
The list is kept in `virtual-buckets.json` in the configuration folder of the user, shared with the [ebrains-bucket-sync](https://github.com/ehennestad/ebrains-bucket-sync) package: `~/Library/Application Support/ebrains-bucket-sync` on macOS, `%LOCALAPPDATA%\ebrains-bucket-sync` on Windows and `~/.config/ebrains-bucket-sync` elsewhere, or the folder `EBRAINS_BUCKET_SYNC_CONFIG_DIR` names.

### 3) Download Knowledge Graph metadata
```matlab
kgClient = ebrains.kg.api.InstancesClient();
instance = kgClient.getInstance("08ab00ea-3e19-4300-9d9f-c0ef0ec8e445");
```
Lookups default to the `RELEASED` stage. Pass a stage vector in order of preference to fall back to unreleased drafts:
```matlab
instance = kgClient.getInstance(identifier, ["RELEASED", "IN_PROGRESS"]);
```

### 4) Search and create collabs, add team members, create or delete the bucket
```matlab
collabClient = ebrains.collab.api.CollabsClient();
collabs = collabClient.searchCollabs(limit=50);
collabClient.createCollab("my-collab", "My collab")
collabClient.addTeamUser("my-collab", "editor", "username")

% A new collab has no bucket until one is created for it
bucketClient = ebrains.bucket.api.BucketsClient();
bucketClient.createBucket("my-collab")
```

> [!NOTE]
> The Collaboratory servers are offline as of December 2026. `wiki.ebrains.eu` answers every request with a page that says the wiki is unavailable, and `wiki-int.ebrains.eu` answers 403 (Forbidden). The methods of `CollabsClient` raise an error for these answers. The [EBRAINS status page](https://status.ebrains.eu/status/all) shows the state of the servers.

`createCollab` creates a private collab; give `public=true` for a public one.

The integration server of the Collaboratory answers 403 (Forbidden) to a request for a new collab for some seconds after it is created, so a request that follows `createCollab` directly may need to be repeated. `searchCollabs` can leave the new collab out for longer than those seconds.

`deleteBucket` deletes the bucket of a collab, but not the collab itself. It asks for no confirmation, and the toolbox cannot restore the bucket:
```matlab
bucketClient.deleteBucket("my-collab")
```

### 5) List your teams and the members of a collab, and add users
```matlab
teams = ebrains.idm.listTeams();
members = ebrains.idm.listTeamMembers("my-collab");
```
`listTeams` returns a table with one row per team of the logged-in user and the variables `Name`, `Title`, `Description` and `Id`. The team of a collab has the name of the collab.

The argument of `listTeamMembers` is the name of the collab, not its title. A name that no collab has is reported as "Access Denied". The result is a table with one row per member and the variables `Name`, `Type` (`"user"`, `"unit"` or `"group"`) and `Role` (`"administrator"`, `"editor"` or `"viewer"`).

`addTeamUser` of `ebrains.idm.api.TeamsClient` gives a user a role in the team through the Identity Management API:
```matlab
teamsClient = ebrains.idm.api.TeamsClient();
teamsClient.addTeamUser("my-collab", "editor", "username")
```
It makes the same change as `addTeamUser` of `CollabsClient`. On the integration server it also raises the role of a user who is in the team already, and its errors say whether the user holds the role or a higher one.

More complete examples are in [`src/ebrains/examples`](src/ebrains/examples).

## Integration environment
EBRAINS has an integration environment for testing beside the production environment. `ebrains.useEnvironment("int")` switches the current MATLAB session to it: logins then go to `iam-int.ebrains.eu`, collab requests to `wiki-int.ebrains.eu`, bucket requests to `data-proxy-int.ebrains.eu` and team requests to `idm-int.ebrains.eu`. `ebrains.useEnvironment("prod")` switches back. To keep an environment for later sessions, save it with `ebrains.setpref(Environment="int")`. An environment set with `ebrains.useEnvironment` takes precedence over the saved one until MATLAB closes.

A virtual bucket belongs to the environment it was made in, and the browser, `ebrains.bucket.createVirtualBucket` and the sync functions refuse it in the other one. A sync with `DryRun=true` still lists the bucket of the current environment, changes nothing, and gives the refusal in the `Message` column of its result. For `int`, the environment is written in `.ebrains/bucket.json` of the folder; a file without it stands for `prod`.

The toolbox keeps one login per environment, and `ebrains.logout()` removes them all. A token in `EBRAINS_TOKEN` is used in whichever environment is current. The Knowledge Graph clients work in the `prod` environment only: the `Server` option of each method selects between the Knowledge Graph servers of that environment, and a request made in `int` raises an error.

## Running without a display
Scheduled jobs and CI runners have no browser to log in with and no screen for progress dialogs. Three settings cover that:

- **`EBRAINS_TOKEN`** holds an access token to use instead of logging in. It is used while it is valid, and the toolbox cannot renew it. Once it has expired, a request uses the token of a device flow login when there is an active one, and is sent without a token otherwise. A request that is refused for lack of a token raises an error that says to run `ebrains.login()`. A login opens in the browser only when the `AutoLogin` preference is true; its default is false. The token in the variable is used in whichever environment is current, whichever one issued it: with a valid `prod` token in the variable, requests made in `int` send that token to the `int` servers, and `ebrains.login()` returns without logging in.
- **`EBRAINS_MATLAB_FORCE_CLIENT_CREDENTIALS_OAUTH_FLOW`** set to `"true"` turns the device flow off: when there is neither a client credentials login nor a valid `EBRAINS_TOKEN`, a request raises `EBRAINS:IAM:Unauthenticated`. An unattended job then fails at once, where it would otherwise send its requests without a token or, with `AutoLogin` true, wait for a browser login nobody will complete.
- **`DisplayMode="Command Window"`**, an option of `ebrains.bucket.uploadFile` and `ebrains.bucket.downloadFile`, prints transfer progress instead of opening a dialog.

## See Also
### [openMINDS KG Sync](https://github.com/ehennestad/openminds-kg-sync)
A MATLAB toolbox that builds upon the EBRAINS MATLAB KG API to provide high-level functions for synchronizing [openMINDS](https://openminds.docs.om-i.org/en/latest/) metadata to and from the [EBRAINS Knowledge Graph](https://docs.kg.ebrains.eu). It offers convenient methods like `kglist`, `kgpull`, and `kgsave` for working with [openMINDS metadata types](https://github.com/openMetadataInitiative/openMINDS_MATLAB), handling serialization and deserialization of instances. If you need to work with structured neuroscience metadata using the openMINDS standard, this toolbox provides a streamlined interface on top of the lower-level `ebrains.kg.api.InstancesClient` functionality.

## Contributing
- Open an issue to discuss ideas/bugs.
- Fork, create a feature branch, add tests where practical, and open a PR.

See [CONTRIBUTING.md](.github/CONTRIBUTING.md) for how to run the tests.

## License
Released under the [MIT License](LICENSE). The bundled transfer package in [`src/ebrains/external/+ebrains/+external/+webprogress`](src/ebrains/external/+ebrains/+external/+webprogress) is distributed under its own MIT License, in the `LICENSE` file beside it, whose notice has to be kept with any copy of that package.

The banner of this README and the toolbox image contain the EBRAINS logo, credited to EBRAINS and used unaltered under the [CC BY-ND 4.0](https://creativecommons.org/licenses/by-nd/4.0/) licence of the logo files.

## Acknowledgements
The Device Flow authentication was inspired by and modified from:
https://github.com/xgui3783/ebrains-iam-util/tree/main
