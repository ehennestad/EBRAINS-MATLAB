function actions = fromBucket(bucketName, localFolder, options)
% fromBucket - Make a local folder match a Data Proxy bucket
%
%   Syntax:
%       ebrains.bucket.sync.fromBucket(bucketName, localFolder) downloads
%       the objects of the bucket that localFolder does not have or that
%       have changed, the way rsync does. Files that are unchanged are not
%       downloaded again, so running the sync again after an interruption
%       picks up where it stopped. The folder is created if it does not
%       exist, and the folders of the object names are created below it.
%
%       ebrains.bucket.sync.fromBucket(..., Prefix=FOLDER) syncs a folder of
%       the bucket instead of all of it. Paths below localFolder are then
%       relative to that folder.
%
%       ebrains.bucket.sync.fromBucket(..., Delete=true) also deletes the
%       local files that the bucket does not have, which makes localFolder
%       an exact mirror of the bucket (or of the folder of it).
%
%       actions = ebrains.bucket.sync.fromBucket(...) returns a table with
%       one row per file, and what was done with it.
%
%   Input Arguments
%       bucketName  : Name of the bucket to download
%       localFolder : Folder to make match it
%
%   Name-Value Arguments
%       Prefix      : Folder of the bucket to sync, such as "results/".
%                     Default is "", the whole bucket.
%       Delete      : Delete the local files that the bucket does not
%                     have. Default is false, which keeps them.
%       Comparison  : How a file that localFolder has is judged changed:
%                     "SizeAndTime" - (default) the sizes differ, or the
%                                     object was uploaded after the local
%                                     file was last changed
%                     "Size"        - the sizes differ
%                     "Checksum"    - the sizes or the MD5 checksums
%                                     differ. Reads every local file of
%                                     the same size as its object. Where
%                                     the bucket reports no checksum, the
%                                     file is judged as for "SizeAndTime".
%                                     The checksum of an object uploaded
%                                     in segments is not one of its
%                                     content, so such an object is
%                                     transferred on every sync; objects
%                                     above 5 GB are always segmented and
%                                     are judged by time instead.
%                     A local file that was edited after it was downloaded
%                     keeps its edits under "SizeAndTime" if its size is
%                     unchanged. Use "Checksum" to replace it too.
%       Include     : Wildcard patterns of the paths to sync, such as
%                     ["*.nwb", "sub-01/*"], with the rules of Exclude.
%                     When given, only files that match a pattern are
%                     downloaded or deleted; the others are left alone as
%                     excluded files are. Exclude applies after Include.
%                     See ebrains.bucket.sync.internal.includeFiles.
%       Exclude     : Wildcard patterns of paths to leave out, such as
%                     [".git", "*.tmp", "raw/scratch"]. Excluded files are
%                     neither downloaded nor deleted. See
%                     ebrains.bucket.sync.internal.excludeFiles for the rules.
%       ExcludeFrom : Files of exclude patterns, one per line, in the
%                     layout of a .gitignore file. Their patterns are added
%                     to Exclude. See
%                     ebrains.bucket.sync.internal.parseExcludeFile for the
%                     layout.
%       DryRun      : Only plan: list what would be downloaded and deleted,
%                     and change nothing. A deletion that a real run would
%                     refuse (see MaxDelete and below) is listed as skipped
%                     with the reason. Default is false.
%       MaxDelete   : Most local files the sync may delete. If the plan
%                     deletes more, the sync stops before it changes
%                     anything. Default is Inf.
%       Verbose     : Print the plan and the progress. Default is true.
%       DisplayMode : Where the progress of each download is shown:
%                     "Command Window" (default) or "Dialog Box".
%       Client      : ebrains.bucket.api.BucketsClient that sends the
%                     requests. Meant for tests and custom clients; a
%                     default client is created otherwise.
%       Downloader  : Function that downloads a signed URL to a file, as
%                     for ebrains.bucket.downloadFile. Meant for tests.
%
%   Output Arguments
%       actions : Table with one row per file found on either side, and
%                 the variables
%                 Path    - Path relative to localFolder and Prefix
%                 Action  - "download", "delete" or "none"
%                 Reason  - "new", "size", "newer", "checksum",
%                           "unchanged", "extraneous" for a local file
%                           the bucket does not have, or "placeholder"
%                           for the empty placeholder of a removed object
%                           in a virtual bucket (see below)
%                 Bytes   - Size of the file
%                 Status  - "done", "failed", "skipped", "planned" (with
%                           DryRun), or "" for no action
%                 Message - Why an action failed or was skipped, or a
%                           note on a download that was done
%
%   A file that fails to download does not stop the sync. The other files
%   are downloaded, nothing is deleted, and a warning names the failure.
%   Run the sync again to retry. Each download is written to a temporary
%   file first, so a failed download leaves the local file as it was, and
%   the size of each download is checked against the object. Each
%   download is given the modification time of its object, so that a
%   later sync in either direction finds it unchanged. An upload cannot do
%   the same: the object takes the time of the upload, which is later
%   than that of the local file. A sync from the bucket into the folder
%   that ebrains.bucket.sync.toBucket uploaded from therefore downloads
%   each file of the same size once more, after which the times agree.
%   Comparison="Checksum" avoids that for objects the bucket reports a
%   checksum for.
%
%   A subfolder of localFolder that cannot be read is skipped by dir
%   without an error, so its files are missing from the listing. The sync
%   then warns and deletes nothing.
%
%   On a file system that ignores case, such as the default ones of macOS
%   and Windows, an object and a local file whose names differ only in
%   case are the same file: a download writes into the local file, which
%   keeps its name. Of objects whose names differ from each other only in
%   case, only the first in the listing can be stored there; the others
%   are left out with a warning.
%
%   When localFolder is a virtual bucket (see
%   ebrains.bucket.createVirtualBucket), the sync must be of its bucket and
%   prefix and run in its environment (see ebrains.useEnvironment), and the
%   listing it made becomes the manifest of the folder. The empty
%   placeholder of an object removed since the last listing stands for
%   nothing, so it is deleted whether or not Delete is set, as "delete"
%   with Reason "placeholder". It is read again right before: a file that
%   holds data by then was written into since the folder was listed, and is
%   kept with a warning, as "skipped", since its data may exist nowhere
%   else. A placeholder the sync did not delete, because the deletions were
%   held back, the deletion failed or the include or exclude patterns left
%   the file out of the sync, keeps its manifest entry as long as the file
%   is still empty, so that ebrains.bucket.sync.toBucket still knows it for
%   a placeholder rather than upload it as a new, empty object.
%
%   The sync refuses to delete everything: with Delete=true and an empty
%   bucket or folder of it, or one where Include and Exclude leave no
%   object to sync, it stops with an error before it changes anything,
%   since that is more often a wrong prefix or pattern than what is wanted.
%   Folders that become empty when their files are deleted are kept.
%
%   An object whose name ends in ".sync-part" or ".multipart_manifest.json"
%   is neither downloaded nor deleted, whatever Include and Exclude say,
%   and a local file of such a name is left alone too: a download is
%   received in a file of the first kind next to its target, and the
%   ebrains-bucket-sync package keeps a manifest of the second kind next to
%   a file during a multipart upload, so such a file holds no data of its
%   own and remains only when a process is killed during the transfer (see
%   ebrains.bucket.sync.internal.isTransferLeftover). An object given such
%   a name on purpose is left out as well.
%
%   Example:
%       % See what would happen, then mirror a folder of a bucket locally
%       ebrains.bucket.sync.fromBucket("my-bucket", "data", ...
%           Prefix="sub-01", Delete=true, DryRun=true);
%       ebrains.bucket.sync.fromBucket("my-bucket", "data", ...
%           Prefix="sub-01", Delete=true);
%
%   The options other than Client are those of ebrains.bucket.sync.SyncOptions,
%   which holds their defaults and validation.
%
%   See also ebrains.bucket.sync.toBucket, ebrains.bucket.sync.SyncOptions,
%   ebrains.bucket.downloadFile, ebrains.bucket.createVirtualBucket

    arguments
        bucketName (1,1) string {mustBeNonzeroLengthText}
        localFolder (1,1) string {mustBeNonzeroLengthText}
        options.?ebrains.bucket.sync.SyncOptions
        options.Client (1,1) ebrains.bucket.api.BucketsClient = ebrains.bucket.api.BucketsClient()
    end

    if isfile(localFolder)
        error('EBRAINS:Bucket:Sync:TargetIsFile', ...
            'The target "%s" is a file. Give the path of a folder.', localFolder)
    end

    client = options.Client;
    syncOptions = ebrains.bucket.sync.SyncOptions.fromStruct(rmfield(options, "Client"));

    actions = ebrains.bucket.sync.internal.runSync("FromBucket", localFolder, bucketName, syncOptions, client);

    if nargout == 0
        clear actions
    end
end
