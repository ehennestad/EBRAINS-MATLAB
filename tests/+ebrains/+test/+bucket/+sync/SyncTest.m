classdef SyncTest < matlab.unittest.TestCase
    % SyncTest - Unit tests for syncing local folders with Data Proxy buckets
    %
    % The planning and listing helpers are tested on their own, and
    % ebrains.bucket.sync.toBucket and ebrains.bucket.sync.fromBucket with a
    % MockBucketsClient and stand-ins for the uploader and downloader, so
    % no request reaches the Data Proxy. A listing is answered by two
    % canned responses: the bucket stat, whose object count ends the
    % listing, and one page.

    properties
        Client ebrains.mocks.MockBucketsClient
        Folder string
    end

    methods (TestMethodSetup)
        function setUp(testCase)
            testCase.Client = ebrains.mocks.MockBucketsClient();
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Folder = string(folderFixture.Folder);
        end
    end

    methods (Test)
        %% planSync
        function testPlanCopiesNewAndChangedFilesAndKeepsExtraneousOnes(testCase)
            source = makeFiles(["new.txt", "same.txt", "grown.txt"], [1, 2, 30]);
            target = makeFiles(["same.txt", "grown.txt", "extra.txt"], [2, 3, 4]);

            plan = ebrains.bucket.sync.internal.planSync(source, target);

            testCase.verifyEqual(plan.Path, ["extra.txt"; "grown.txt"; "new.txt"; "same.txt"]);
            testCase.verifyEqual(plan.Action, ["none"; "copy"; "copy"; "none"]);
            testCase.verifyEqual(plan.Reason, ["extraneous"; "size"; "new"; "unchanged"]);
            testCase.verifyEqual(plan.Bytes, [4; 30; 1; 2]);
        end

        function testPlanDeletesExtraneousFilesWhenAsked(testCase)
            source = makeFiles("a.txt", 1);
            target = makeFiles(["a.txt", "extra.txt"], [1, 4]);

            plan = ebrains.bucket.sync.internal.planSync(source, target, Delete=true);

            testCase.verifyEqual(plan.Action, ["none"; "delete"]);
        end

        function testPlanCopiesFileChangedAfterTarget(testCase)
            t0 = datetime(2024, 1, 1, 12, 0, 0, 'TimeZone', 'UTC');
            source = makeFiles(["changed.txt", "older.txt", "within.txt"], [1, 1, 1], ...
                [t0 + hours(1), t0 - hours(1), t0 + seconds(1)]);
            target = makeFiles(["changed.txt", "older.txt", "within.txt"], [1, 1, 1], ...
                [t0, t0, t0]);

            plan = ebrains.bucket.sync.internal.planSync(source, target);

            testCase.verifyEqual(plan.Reason, ["newer"; "unchanged"; "unchanged"]);
        end

        function testPlanBySizeIgnoresTime(testCase)
            t0 = datetime(2024, 1, 1, 'TimeZone', 'UTC');
            source = makeFiles("a.txt", 1, t0 + days(1));
            target = makeFiles("a.txt", 1, t0);

            plan = ebrains.bucket.sync.internal.planSync(source, target, Comparison="Size");

            testCase.verifyEqual(plan.Action, "none");
        end

        function testPlanLeavesFileOfUnknownTime(testCase)
            source = makeFiles("a.txt", 1, datetime(2024, 1, 1, 'TimeZone', 'UTC'));
            target = makeFiles("a.txt", 1);

            plan = ebrains.bucket.sync.internal.planSync(source, target);

            testCase.verifyEqual(plan.Reason, "unchanged");
        end

        function testPlanByChecksumComparesContentOfSameSize(testCase)
            % The checksum decides where it is known on both sides, even
            % against the time, and the time decides where it is not.
            t0 = datetime(2024, 1, 1, 'TimeZone', 'UTC');
            source = makeFiles(["edited.txt", "same.txt", "unknown.txt"], [1, 1, 1], ...
                [t0, t0 + days(1), t0 + days(1)], ["aaa", "bbb", ""]);
            target = makeFiles(["edited.txt", "same.txt", "unknown.txt"], [1, 1, 1], ...
                [t0 + days(1), t0, t0], ["ccc", "BBB", "ddd"]);

            plan = ebrains.bucket.sync.internal.planSync(source, target, Comparison="Checksum");

            testCase.verifyEqual(plan.Reason, ["checksum"; "unchanged"; "newer"]);
        end

        function testPlanIgnoringCaseMatchesNamesThatDifferInCase(testCase)
            source = makeFiles(["Data.txt", "new.txt"], [3, 1]);
            target = makeFiles(["data.txt", "extra.txt"], [2, 1]);

            plan = ebrains.bucket.sync.internal.planSync(source, target, Delete=true, IgnoreCase=true);

            testCase.verifyEqual(plan.Path, ["Data.txt"; "extra.txt"; "new.txt"]);
            testCase.verifyEqual(plan.Action, ["copy"; "delete"; "copy"]);
            testCase.verifyEqual(plan.Reason, ["size"; "extraneous"; "new"]);

            exactPlan = ebrains.bucket.sync.internal.planSync(source, target, Delete=true);
            testCase.verifyEqual(exactPlan.Action(exactPlan.Path == "data.txt"), "delete");
        end

        function testPlanOfEmptySides(testCase)
            empty = makeFiles(strings(0, 1), zeros(0, 1));

            plan = ebrains.bucket.sync.internal.planSync(empty, empty);

            testCase.verifyEqual(height(plan), 0);
            testCase.verifyEqual(plan.Properties.VariableNames, {'Path', 'Action', 'Reason', 'Bytes'});
        end

        %% excludeFiles
        function testExcludeMatchesNamesAtAnyDepthAndAnchoredPaths(testCase)
            files = makeFiles(["a.tmp", "sub/b.tmp", "sub/b.tmpx", ".git/config", ...
                "src/.git/HEAD", "raw/scratch/x.dat", "other/raw/scratch/y.dat", "keep.txt"], ...
                ones(1, 8));

            kept = ebrains.bucket.sync.internal.excludeFiles(files, ["*.tmp", ".git", "/raw/scratch"]);

            testCase.verifyEqual(kept.Path, ["sub/b.tmpx"; "other/raw/scratch/y.dat"; "keep.txt"]);
        end

        function testIncludeKeepsMatchesAtAnyDepthAndAnchoredPaths(testCase)
            files = makeFiles(["a.nwb", "sub-01/b.nwb", "sub-01/ses-1/c.dat", "sub-02/d.dat", ...
                "x_ephys/e.dat", "f_ephys.dat", "other/sub-01/g.dat"], ones(1, 7));

            kept = ebrains.bucket.sync.internal.includeFiles(files, ["*.nwb", "sub-01/*", "*_ephys*"]);

            testCase.verifyEqual(kept.Path, ["a.nwb"; "sub-01/b.nwb"; "sub-01/ses-1/c.dat"; ...
                "x_ephys/e.dat"; "f_ephys.dat"]);
        end

        function testIncludeWithoutPatternsKeepsEveryFile(testCase)
            files = makeFiles(["a.txt", "sub/b.txt"], [1, 1]);

            kept = ebrains.bucket.sync.internal.includeFiles(files, string.empty);

            testCase.verifyEqual(kept, files);
        end

        function testIncludeOfEmptyTextKeepsEveryFile(testCase)
            files = makeFiles(["a.nwb", "sub/b.dat"], [1, 1]);

            testCase.verifyEqual(ebrains.bucket.sync.internal.includeFiles(files, ""), files);
            kept = ebrains.bucket.sync.internal.includeFiles(files, ["", "*.nwb"]);
            testCase.verifyEqual(kept.Path, "a.nwb");
        end

        function testIncludeIgnoresCaseWhenAsked(testCase)
            files = makeFiles(["a.NWB", "b.dat"], [1, 1]);

            kept = ebrains.bucket.sync.internal.includeFiles(files, "*.nwb", IgnoreCase=true);

            testCase.verifyEqual(kept.Path, "a.NWB");
        end

        function testExcludeIgnoresTrailingSlashLikeGitignore(testCase)
            files = makeFiles([".git/config", "src/.git/HEAD", "build/a.o", "raw/scratch/x.dat", ...
                "other/raw/scratch/y.dat", "keep.txt"], ones(1, 6));

            kept = ebrains.bucket.sync.internal.excludeFiles(files, [".git/", "build/", "/raw/scratch/"]);

            testCase.verifyEqual(kept.Path, ["other/raw/scratch/y.dat"; "keep.txt"]);
        end

        function testExcludeDoubleStarMatchesAnyNumberOfFolders(testCase)
            % As in a .gitignore file, "**/" and "/**/" also match no
            % folder at all, and "/**" everything below a folder.
            files = makeFiles(["cache/big.dat", "x/cache/y.dat", "a/b", "a/x/b", "a/x/y/b", ...
                "logs/1.log", "logs/sub/2.log", "keep.txt"], ones(1, 8));

            kept = ebrains.bucket.sync.internal.excludeFiles(files, ["**/cache", "a/**/b", "logs/**"]);

            testCase.verifyEqual(kept.Path, "keep.txt");
        end

        function testExcludeLeadingSlashAnchorsToTheRoot(testCase)
            files = makeFiles(["build/a.o", "sub/build/b.o", "build"], ones(1, 3));

            kept = ebrains.bucket.sync.internal.excludeFiles(files, "/build");

            testCase.verifyEqual(kept.Path, "sub/build/b.o");
        end

        function testExcludeIgnoresCaseWhenAsked(testCase)
            files = makeFiles(["cache.TMP", "Cache/a.dat", "keep.txt"], ones(1, 3));

            keptWithCase = ebrains.bucket.sync.internal.excludeFiles(files, ["*.tmp", "cache"]);
            keptWithoutCase = ebrains.bucket.sync.internal.excludeFiles(files, ["*.tmp", "cache"], ...
                IgnoreCase=true);

            testCase.verifyEqual(keptWithCase.Path, ["cache.TMP"; "Cache/a.dat"; "keep.txt"]);
            testCase.verifyEqual(keptWithoutCase.Path, "keep.txt");
        end

        function testExcludeEscapesRegularExpressionCharacters(testCase)
            files = makeFiles(["a(1).txt", "a1.txt", "sub/x.y", "sub/xzy"], ones(1, 4));

            kept = ebrains.bucket.sync.internal.excludeFiles(files, ["a(?).txt", "sub/x.y"]);

            testCase.verifyEqual(kept.Path, ["a1.txt"; "sub/xzy"]);
        end

        %% parseExcludeFile and readExcludeFile
        % The first four tests are the cases of spec/fixtures/exclude-file
        % of the ebrains-bucket-sync Python package.
        function testExcludeFileSkipsCommentsAndBlankLines(testCase)
            text = "# Version control" + newline + ".git/" + newline + newline + "   " + newline ...
                + "  # indented comment" + newline + "*.tmp" + newline;

            patterns = ebrains.bucket.sync.internal.parseExcludeFile(text);

            testCase.verifyEqual(patterns, [".git/"; "*.tmp"]);
        end

        function testExcludeFileRemovesWhitespaceAndByteOrderMark(testCase)
            [cr, tab] = deal(string(char(13)), string(char(9)));
            text = string(char(65279)) + "*.tmp  " + cr + newline + tab + ".DS_Store" + cr ...
                + "__pycache__/" + newline;

            patterns = ebrains.bucket.sync.internal.parseExcludeFile(text);

            testCase.verifyEqual(patterns, ["*.tmp"; ".DS_Store"; "__pycache__/"]);
        end

        function testExcludeFileKeepsHashInsideLine(testCase)
            text = "notes#1.txt" + newline + "*.log # not a comment" + newline;

            patterns = ebrains.bucket.sync.internal.parseExcludeFile(text);

            testCase.verifyEqual(patterns, ["notes#1.txt"; "*.log # not a comment"]);
        end

        function testExcludeFileRefusesNegation(testCase)
            text = "*.txt" + newline + newline + "!keep.txt" + newline;

            try
                ebrains.bucket.sync.internal.parseExcludeFile(text);
                testCase.verifyFail("A file with a negation was parsed.");
            catch exception
                testCase.verifyEqual(string(exception.identifier), "EBRAINS:Bucket:Sync:ExcludeFileNegation");
                testCase.verifySubstring(exception.message, 'Line 3 ("!keep.txt")');
            end
        end

        function testReadExcludeFileNamesTheFileOfARefusedLine(testCase)
            excludeFile = fullfile(testCase.Folder, "dataset.ignore");
            writeFile(excludeFile, "*.txt" + newline + "!keep.txt" + newline);

            try
                ebrains.bucket.sync.internal.readExcludeFile(excludeFile);
                testCase.verifyFail("A file with a negation was read.");
            catch exception
                testCase.verifyEqual(string(exception.identifier), "EBRAINS:Bucket:Sync:ExcludeFileNegation");
                testCase.verifySubstring(exception.message, char(excludeFile));
                testCase.verifySubstring(exception.message, 'Line 2 ("!keep.txt")');
            end
        end

        %% isTransferLeftover
        function testIsTransferLeftoverMatchesTheNamesOfBothTools(testCase)
            % The first two are what an interrupted download leaves behind,
            % the third a name a user chose, the fourth what an interrupted
            % multipart upload of the ebrains-bucket-sync package leaves
            paths = ["a.dat.k3x9.sync-part"; "sub/tp1a2b.sync-part"; "report.sync-part"; ...
                "big.dat.multipart_manifest.json"; "a.dat"; "x.sync-part.bak"; "sync-part"];

            tf = ebrains.bucket.sync.internal.isTransferLeftover(paths);

            testCase.verifyEqual(tf, [true; true; true; true; false; false; false]);
        end

        %% listLocalFiles
        function testListLocalFilesGivesRelativePathsWithSlashes(testCase)
            writeFile(fullfile(testCase.Folder, "top.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "sub", "deeper", "inner.txt"), "abcdef");
            mkdir(fullfile(testCase.Folder, "empty"));

            [files, unreadableFolders] = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            files = sortrows(files, "Path");
            testCase.verifyEqual(files.Path, ["sub/deeper/inner.txt"; "top.txt"]);
            testCase.verifyEmpty(unreadableFolders);
            testCase.verifyEqual(files.Bytes, [6; 3]);
            testCase.verifyEqual(string(files.ModifiedTime.TimeZone), "UTC");
            testCase.verifyLessThan(abs(files.ModifiedTime(2) - datetime('now', 'TimeZone', 'UTC')), minutes(5));
        end

        function testListLocalFilesOfMissingFolderIsEmpty(testCase)
            files = ebrains.bucket.sync.internal.listLocalFiles(fullfile(testCase.Folder, "missing"));
            testCase.verifyEqual(height(files), 0);
        end

        function testListLocalFilesReportsUnreadableFolders(testCase)
            writeFile(fullfile(testCase.Folder, "top.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "sub", "locked", "inner.txt"), "abc");
            makeUnreadable(testCase, fullfile(testCase.Folder, "sub", "locked"));

            [files, unreadableFolders] = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            testCase.verifyEqual(files.Path, "top.txt");
            testCase.verifyEqual(unreadableFolders, "sub/locked");
        end

        function testListLocalFilesDoesNotFollowLinkedFolders(testCase)
            outside = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            writeFile(fullfile(outside, "elsewhere.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "top.txt"), "abc");
            makeFolderLink(testCase, outside, fullfile(testCase.Folder, "sub", "link"));

            [files, unreadableFolders, linkedFolders] = ...
                ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            testCase.verifyEqual(files.Path, "top.txt");
            testCase.verifyEmpty(unreadableFolders);
            testCase.verifyEqual(linkedFolders, "sub/link");
        end

        function testListLocalFilesLeavesOutTheFileOfAnInterruptedDownload(testCase)
            % A download is received in a temporary file next to its target,
            % which a MATLAB process killed during the download leaves
            % behind. The downloader records the name of that file and
            % fails, and the test writes a file under the recorded name.
            addDownloadUrls(testCase.Client, 1);
            [downloader, getTarget] = recordingFailedDownloader();
            testCase.verifyError(@() ebrains.bucket.sync.internal.downloadAndReplace( ...
                "my-bucket", "a.dat", fullfile(testCase.Folder, "a.dat"), ...
                Client=testCase.Client, Downloader=downloader), 'SyncTest:DownloadInterrupted');
            testCase.assertTrue(startsWith(getTarget(), testCase.Folder), ...
                'The download is received next to its target.');
            writeFile(getTarget(), "partial");

            files = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            testCase.verifyEmpty(files.Path);
        end

        function testListLocalFilesLeavesOutTheFileTheDownloaderReceivesIn(testCase)
            % ebrains.external.webprogress.download receives a download in
            % a temporary file of its own next to the target, under the
            % suffix it is given, and renames it over the target at the
            % end. A MATLAB process killed during the download leaves that
            % file behind, so the sync asks for the suffix every sync
            % leaves out. The downloader here receives the file the way
            % the real one does and then fails.
            addDownloadUrls(testCase.Client, 1);
            [downloader, getReceivedFile] = receivingFailedDownloader();
            testCase.verifyError(@() ebrains.bucket.sync.internal.downloadAndReplace( ...
                "my-bucket", "a.dat", fullfile(testCase.Folder, "a.dat"), ...
                Client=testCase.Client, Downloader=downloader), 'SyncTest:DownloadInterrupted');
            receivedFile = getReceivedFile();
            testCase.assertTrue(isfile(receivedFile), 'The received file is left behind.');
            testCase.verifyTrue(endsWith(receivedFile, ".sync-part"), ...
                'The downloader is asked to receive the object under the .sync-part suffix.');

            files = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            testCase.verifyEmpty(files.Path);
        end

        %% assertNotBelowLinkedFolder
        function testAssertNotBelowLinkedFolderNamesTheLinkedFolder(testCase)
            outside = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            makeFolderLink(testCase, outside, fullfile(testCase.Folder, "sub", "link"));
            assertNotBelow = @(relativePath) ebrains.bucket.sync.internal.assertNotBelowLinkedFolder( ...
                testCase.Folder, relativePath, "set/" + relativePath);

            % Folders that are no links, and ones that do not exist, pass
            assertNotBelow("a.txt")
            assertNotBelow("sub/a.txt")
            assertNotBelow("sub/other/deep/a.txt")

            exception = captureError(@() assertNotBelow("sub/link/deep/a.txt"));

            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:Sync:LocalFolderIsLink');
            testCase.verifySubstring(exception.message, '"set/sub/link/deep/a.txt"');
            testCase.verifySubstring(exception.message, fullfile(testCase.Folder, "sub", "link"));
        end

        %% listLocalFile
        function testListLocalFileReadsOneFileAsTheListingDoes(testCase)
            writeFile(fullfile(testCase.Folder, "top.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "sub", "inner.txt"), "abcdef");
            allFiles = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);

            file = ebrains.bucket.sync.internal.listLocalFile(testCase.Folder, "sub/inner.txt");

            testCase.verifyEqual(file, allFiles(allFiles.Path == "sub/inner.txt", :));
        end

        function testListLocalFileOfAFolderOrMissingFileHasNoRows(testCase)
            writeFile(fullfile(testCase.Folder, "sub", "inner.txt"), "abc");

            folder = ebrains.bucket.sync.internal.listLocalFile(testCase.Folder, "sub");
            missing = ebrains.bucket.sync.internal.listLocalFile(testCase.Folder, "sub/missing.txt");

            testCase.verifyEqual(height(folder), 0);
            testCase.verifyEqual(height(missing), 0);
            testCase.verifyEqual(string(folder.Properties.VariableNames), ["Path", "Bytes", "ModifiedTime", "Hash"]);
        end

        function testListLocalFileReadsFileUnderAnotherCaseWhereCaseIsIgnored(testCase)
            % A local file matched to an object of the same name in another
            % case carries the path of the object, and is read under it.
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "data.txt"), "abc");

            file = ebrains.bucket.sync.internal.listLocalFile(testCase.Folder, "Data.txt");

            testCase.verifyEqual(file.Path, "Data.txt");
            testCase.verifyEqual(file.Bytes, 3);
        end

        %% deletePlaceholder
        function testDeletePlaceholderDeletesAnEmptyFile(testCase)
            writeFile(fullfile(testCase.Folder, "sub", "gone.txt"), "");

            wasDeleted = ebrains.bucket.sync.internal.deletePlaceholder(testCase.Folder, "sub/gone.txt");

            testCase.verifyTrue(wasDeleted);
            testCase.verifyFalse(isfile(fullfile(testCase.Folder, "sub", "gone.txt")));
        end

        function testDeletePlaceholderKeepsAFileThatHoldsData(testCase)
            % The file was an empty placeholder when the folder was listed
            % and was written into since, so its data may exist nowhere else
            writeFile(fullfile(testCase.Folder, "gone.txt"), "new data");

            wasDeleted = ebrains.bucket.sync.internal.deletePlaceholder(testCase.Folder, "gone.txt");

            testCase.verifyFalse(wasDeleted);
            testCase.verifyEqual(fileread(fullfile(testCase.Folder, "gone.txt")), 'new data');
        end

        function testDeletePlaceholderOfAMissingFileHasNothingToDo(testCase)
            wasDeleted = ebrains.bucket.sync.internal.deletePlaceholder(testCase.Folder, "gone.txt");

            testCase.verifyTrue(wasDeleted);
        end

        %% caseCollidingDeletions
        function testCaseCollidingDeletionsFindsObjectsNamedLikeALocalFileInAnotherCase(testCase)
            local = ebrains.bucket.sync.internal.makeFileTable(["A.txt"; "b.txt"], [3; 3]);
            remote = ebrains.bucket.sync.internal.makeFileTable(["A.txt"; "a.txt"; "extra.txt"], [3; 3; 1]);
            plan = ebrains.bucket.sync.internal.planSync(local, remote, Delete=true);
            testCase.assertEqual(plan.Path, ["A.txt"; "a.txt"; "b.txt"; "extra.txt"]);

            [isCollision, localPaths] = ebrains.bucket.sync.internal.caseCollidingDeletions(plan, local);

            testCase.verifyEqual(isCollision, [false; true; false; false]);
            testCase.verifyEqual(localPaths, [""; "A.txt"; ""; ""]);
        end

        function testCaseCollidingDeletionsFindsNothingWithoutDeletions(testCase)
            local = ebrains.bucket.sync.internal.makeFileTable("A.txt", 3);
            remote = ebrains.bucket.sync.internal.makeFileTable(["A.txt"; "a.txt"], [3; 3]);
            plan = ebrains.bucket.sync.internal.planSync(local, remote, Delete=false);

            isCollision = ebrains.bucket.sync.internal.caseCollidingDeletions(plan, local);

            testCase.verifyEqual(isCollision, [false; false]);
        end

        %% listRemoteFiles
        function testListRemoteFilesStripsPrefixAndLeavesOutFolders(testCase)
            addListing(testCase.Client, makeObjects( ...
                ["set/a.txt", "set/sub", "set/sub/b.txt", "set/marker/"], [3, 0, 5, 0], ...
                ["2024-05-03T10:22:33.123456", "", "2024-05-03T10:22:33Z", ""], ...
                ["ABCDEF", "", "1234-2", ""]));

            files = ebrains.bucket.sync.internal.listRemoteFiles("my-bucket", "set/", testCase.Client);

            testCase.Client.verifyRequestURL(1, 'prefix=set');
            % The page after the last is requested, to see that it is empty
            testCase.Client.verifyRequestURL(2, 'marker=set');
            testCase.verifyEqual(files.Path, ["a.txt"; "sub/b.txt"]);
            testCase.verifyEqual(files.Bytes, [3; 5]);
            testCase.verifyEqual(files.ModifiedTime, ...
                repmat(datetime(2024, 5, 3, 10, 22, 33, 'TimeZone', 'UTC'), 2, 1));
            testCase.verifyEqual(files.Hash, ["abcdef"; ""], ...
                'The checksum of a multipart upload is not one of the content.');
        end

        function testListRemoteFilesLeavesOutNamesThatEscapeTheFolder(testCase)
            addListing(testCase.Client, makeObjects( ...
                ["../evil.txt", "sub/../../evil.sh", "back\slash.txt", "a//b.txt", "C:/drive.txt", ...
                 "ok.txt", "sub/ok.txt"], ...
                [1, 1, 1, 1, 1, 1, 1]));

            files = testCase.verifyWarning( ...
                @() ebrains.bucket.sync.internal.listRemoteFiles("my-bucket", "", testCase.Client), ...
                'EBRAINS:Bucket:UnsafeObjectName');

            testCase.verifyEqual(files.Path, ["ok.txt"; "sub/ok.txt"]);
        end

        function testListRemoteFilesReadsTimesWithOffsets(testCase)
            addListing(testCase.Client, makeObjects(["a.txt", "b.txt", "c.txt", "d.txt"], [1, 1, 1, 1], ...
                ["2024-05-03T12:22:33+02:00", "2024-05-03T12:22:33.5+0200", "2024-05-03T10:22:33Z", "not a time"]));

            files = ebrains.bucket.sync.internal.listRemoteFiles("my-bucket", "", testCase.Client);

            expected = datetime(2024, 5, 3, 10, 22, 33, 'TimeZone', 'UTC');
            testCase.verifyEqual(files.ModifiedTime(1:3), repmat(expected, 3, 1));
            testCase.verifyTrue(isnat(files.ModifiedTime(4)));
        end

        function testListRemoteFilesDropsChecksumOfLargeObject(testCase)
            % An object above 5 GiB is held as segments behind a manifest,
            % whose checksum is not one of the content.
            addListing(testCase.Client, makeObjects(["big.bin", "small.bin"], [6 * 1024^3, 1], ...
                ["", ""], ["abcdef", "abcdef"]));

            files = ebrains.bucket.sync.internal.listRemoteFiles("my-bucket", "", testCase.Client);

            testCase.verifyEqual(files.Hash, [""; "abcdef"]);
        end

        function testListRemoteFilesOfEmptyBucket(testCase)
            addListing(testCase.Client, makeObjects(string.empty));

            files = ebrains.bucket.sync.internal.listRemoteFiles("my-bucket", "", testCase.Client);

            testCase.verifyEqual(height(files), 0);
        end

        %% computeMD5
        function testComputeMd5OfKnownContent(testCase)
            filePath = fullfile(testCase.Folder, "abc.txt");
            writeFile(filePath, "abc");

            hash = ebrains.bucket.sync.internal.computeMD5(filePath);

            testCase.verifyEqual(hash, "900150983cd24fb0d6963f7d28e17f72");
        end

        %% toBucket
        function testSyncToBucketUploadsNewAndChangedFiles(testCase)
            writeFile(fullfile(testCase.Folder, "new.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "sub", "grown.txt"), "abcdef");
            writeFile(fullfile(testCase.Folder, "same.txt"), "abc");
            % The objects were uploaded after the local files were written
            future = "2100-01-01T00:00:00";
            addListing(testCase.Client, makeObjects( ...
                ["results/sub/grown.txt", "results/same.txt"], [3, 3], [future, future]));
            addUploadUrls(testCase.Client, 2);
            [uploader, getUploads] = recordingUploader();

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Prefix="/results", Uploader=uploader, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["new.txt"; "same.txt"; "sub/grown.txt"]);
            testCase.verifyEqual(actions.Action, ["upload"; "none"; "upload"]);
            testCase.verifyEqual(actions.Status, ["done"; ""; "done"]);
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/results/new.txt');
            testCase.Client.verifyRequestURL(4, '/buckets/my-bucket/results/sub/grown.txt');
            uploads = getUploads();
            testCase.verifyEqual(uploads, ...
                [fullfile(testCase.Folder, "new.txt"); fullfile(testCase.Folder, "sub", "grown.txt")]);
        end

        function testSyncToBucketUploadsFileChangedAfterUpload(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            addListing(testCase.Client, makeObjects("a.txt", 3, "2000-01-01T00:00:00"));
            addUploadUrls(testCase.Client, 1);

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Uploader=recordingUploader(), Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Reason, "newer");
            testCase.verifyEqual(actions.Status, "done");
        end

        function testSyncToBucketDryRunChangesNothing(testCase)
            writeFile(fullfile(testCase.Folder, "new.txt"), "abc");
            addListing(testCase.Client, makeObjects("extra.txt", 1));

            output = evalc(['actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ' ...
                'Delete=true, DryRun=true, Client=testCase.Client);']);

            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, ...
                'Only the listing may be requested.');
            testCase.verifyEqual(actions.Status, ["planned"; "planned"]); %#ok<NODEF> assigned by evalc
            testCase.verifySubstring(output, '[DryRun] Delete extra.txt');
            testCase.verifySubstring(output, '[DryRun] Upload new.txt');
        end

        function testSyncToBucketDryRunShowsARefusalInsteadOfStopping(testCase)
            writeFile(fullfile(testCase.Folder, "new.txt"), "abc");
            addListing(testCase.Client, makeObjects(["x.txt", "y.txt"], [1, 1]));

            output = evalc(['actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ' ...
                'Delete=true, MaxDelete=1, DryRun=true, Client=testCase.Client);']);

            testCase.verifyEqual(actions.Status, ["planned"; "skipped"; "skipped"]); %#ok<NODEF> assigned by evalc
            testCase.verifySubstring(char(actions.Message(2)), 'more than MaxDelete (1)');
            testCase.verifySubstring(output, 'A real run would stop before changing anything');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncToBucketWarnsWhenTheListingHasNoTimes(testCase)
            % Without times, the default comparison cannot see a changed
            % file of the same size, which must not pass in silence.
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            addListing(testCase.Client, makeObjects("a.txt", 3));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Client=testCase.Client, Verbose=false), 'EBRAINS:Bucket:Sync:NoRemoteTimes');

            testCase.verifyEqual(actions.Reason, "unchanged");
        end

        function testSyncToBucketDeletesExtraneousObjectsWhenAsked(testCase)
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["data/keep.txt", "data/extra.txt"], [3, 1], ["2100-01-01T00:00:00", ""]));
            testCase.Client.addResponse('OK', struct());

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Prefix="data/", Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Action, ["delete"; "none"]);
            testCase.verifyEqual(actions.Status, ["done"; ""]);
            testCase.Client.verifyRequestMethod(3, 'DELETE');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/data/extra.txt');
        end

        function testSyncToBucketWithIncludeLeavesOtherFilesAndObjectsAlone(testCase)
            writeFile(fullfile(testCase.Folder, "a.nwb"), "abc");
            writeFile(fullfile(testCase.Folder, "notes.txt"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["a.nwb", "old.nwb", "keep.dat"], [3, 1, 1], ["2100-01-01T00:00:00", "", ""]));
            testCase.Client.addResponse('OK', struct());

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Include="*.nwb", Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["a.nwb"; "old.nwb"]);
            testCase.verifyEqual(actions.Action, ["none"; "delete"]);
            testCase.verifyEqual(actions.Status, [""; "done"]);
            testCase.Client.verifyRequestMethod(3, 'DELETE');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/old.nwb');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3, ...
                'notes.txt must not be uploaded and keep.dat must not be deleted.');
        end

        function testSyncToBucketKeepsExtraneousObjectsByDefault(testCase)
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["keep.txt", "extra.txt"], [3, 1], ["2100-01-01T00:00:00", ""]));

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Action, ["none"; "none"]);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncToBucketKeepsObjectWhoseNameDiffersInCaseFromALocalFile(testCase)
            % The folder holds A.txt and cannot hold a.txt next to it, so a
            % pull kept only one of the two objects. The push must not
            % delete the other: it may be the only copy of its data.
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "A.txt"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["A.txt", "a.txt"], [3, 3], ["2100-01-01T00:00:00", ""]));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, ...
                "my-bucket", Delete=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:CaseCollision');

            testCase.verifyEqual(actions.Path, ["A.txt"; "a.txt"]);
            testCase.verifyEqual(actions.Action, ["none"; "delete"]);
            testCase.verifyEqual(actions.Status, [""; "skipped"]);
            testCase.verifySubstring(actions.Message(2), "differs only in case");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, 'No DELETE may be sent.');
        end

        function testSyncToBucketDryRunShowsCaseCollidingDeletionAsSkipped(testCase)
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "A.txt"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["A.txt", "a.txt"], [3, 3], ["2100-01-01T00:00:00", ""]));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, ...
                "my-bucket", Delete=true, DryRun=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:CaseCollision');

            testCase.verifyEqual(actions.Status, [""; "skipped"]);
            testCase.verifySubstring(actions.Message(2), "differs only in case");
        end

        function testSyncToBucketKeepsObjectWhoseNameDiffersInCaseFromAnExcludedFile(testCase)
            % The patterns of a push match names exactly, so data.txt leaves
            % out the local file but not the object Data.txt, which the
            % folder cannot hold next to it all the same.
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "data.txt"), "local");
            addListing(testCase.Client, makeObjects("Data.txt", 6, ""));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, ...
                "my-bucket", Delete=true, Exclude="data.txt", Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:CaseCollision');

            testCase.verifyEqual(actions.Path, "Data.txt");
            testCase.verifyEqual(actions.Status, "skipped");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, 'No DELETE may be sent.');
        end

        function testSyncToBucketLeavesExcludedFilesAlone(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "scratch.tmp"), "abc");
            addListing(testCase.Client, makeObjects( ...
                ["a.txt", "remote.tmp"], [3, 1], ["2100-01-01T00:00:00", ""]));

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Exclude="*.tmp", Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "a.txt");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncToBucketCombinesExcludeAndExcludeFrom(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "scratch.tmp"), "abc");
            writeFile(fullfile(testCase.Folder, ".git", "config"), "abc");
            excludeFile = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "dataset.ignore");
            writeFile(excludeFile, "# version control" + newline + ".git/" + newline);
            addListing(testCase.Client, makeObjects(["a.txt", "remote.tmp", ".git/HEAD"], ...
                [3, 1, 1], ["2100-01-01T00:00:00", "", ""]));

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Exclude="*.tmp", ExcludeFrom=excludeFile, Delete=true, ...
                Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "a.txt");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncToBucketNeverUploadsTransferLeftovers(testCase)
            writeFile(fullfile(testCase.Folder, "a.dat"), "abc");
            % Left behind by a download, and by a multipart upload of the
            % ebrains-bucket-sync package, that a killed process did not finish
            writeFile(fullfile(testCase.Folder, "a.dat.k3x9.sync-part"), "partial");
            writeFile(fullfile(testCase.Folder, "sub", "big.dat.multipart_manifest.json"), "{}");
            addListing(testCase.Client, makeObjects( ...
                ["a.dat", "old.dat.z1.sync-part"], [3, 1], ["2100-01-01T00:00:00", ""]));

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, Uploader=recordingUploader(), Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "a.dat");
            testCase.verifyEqual(actions.Action, "none");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, ...
                'Only the two pages of the listing are requested: nothing is uploaded or deleted.');
        end

        function testSyncToBucketStopsBeforeListingOnRefusedExcludeFile(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            excludeFile = fullfile(testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "dataset.ignore");
            writeFile(excludeFile, "*.txt" + newline + "!a.txt" + newline);

            testCase.verifyError(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                ExcludeFrom=excludeFile, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:ExcludeFileNegation');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testSyncToBucketRefusesToEmptyBucketFromEmptyFolder(testCase)
            addListing(testCase.Client, makeObjects(["a.txt", "b.txt"], [1, 1]));

            testCase.verifyError(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:EmptySource');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncToBucketStopsWhenAPageOfTheListingFails(testCase)
            % A part of the listing must not reach the plan: extra.txt was
            % listed and keep.txt may be on the page that failed, so a
            % plan from the first page would delete or upload wrongly.
            % The error is the one of the request, since a sync cannot
            % continue a listing.
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            testCase.Client.addResponse('OK', makeObjects("extra.txt", 1));
            testCase.Client.addResponse('Forbidden', 'token expired');

            exception = captureError(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, Client=testCase.Client, Verbose=false));

            testCase.verifyClass(exception, "MException");
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:listObjects:Forbidden');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, ...
                'Nothing may be deleted or uploaded after the listing failed.');
        end

        function testSyncToBucketStopsBeforeMoreDeletionsThanAllowed(testCase)
            writeFile(fullfile(testCase.Folder, "new.txt"), "abc");
            addListing(testCase.Client, makeObjects(["x.txt", "y.txt"], [1, 1]));

            testCase.verifyError(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, MaxDelete=1, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:TooManyDeletions');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, ...
                'Nothing may be uploaded before the check.');
        end

        function testSyncToBucketFailedUploadHoldsBackDeletions(testCase)
            writeFile(fullfile(testCase.Folder, "bad.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "good.txt"), "abc");
            addListing(testCase.Client, makeObjects("extra.txt", 1));
            addUploadUrls(testCase.Client, 2);
            refused = matlab.net.http.ResponseMessage(matlab.net.http.StatusLine("HTTP/1.1 403 Forbidden"), [], ...
                matlab.net.http.MessageBody('AccessDenied'));
            accepted = matlab.net.http.ResponseMessage(matlab.net.http.StatusCode.OK);
            uploader = @(source, varargin) deal(~endsWith(source, "bad.txt"), ...
                ifThen(endsWith(source, "bad.txt"), refused, accepted));

            testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, Uploader=uploader, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:Incomplete');

            % The failure is in the table, and the extraneous object is kept
            testCase.verifyEqual(testCase.Client.getRequestCount(), 4, 'No DELETE may be sent.');
            testCase.Client.reset();
            addListing(testCase.Client, makeObjects("extra.txt", 1));
            addUploadUrls(testCase.Client, 2);
            warningState = warning('off', 'EBRAINS:Bucket:Sync:Incomplete');
            testCase.addTeardown(@() warning(warningState));
            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Delete=true, Uploader=uploader, Client=testCase.Client, Verbose=false);
            testCase.verifyEqual(actions.Path, ["bad.txt"; "extra.txt"; "good.txt"]);
            testCase.verifyEqual(actions.Status, ["failed"; "skipped"; "done"]);
            testCase.verifySubstring(char(actions.Message(1)), '403 Forbidden');
        end

        function testSyncToBucketUnreadableFolderHoldsBackDeletions(testCase)
            % The files of a folder that cannot be read are missing from
            % the listing, so their objects look extraneous
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "locked", "inner.txt"), "abc");
            makeUnreadable(testCase, fullfile(testCase.Folder, "locked"));
            future = "2100-01-01T00:00:00";
            addListing(testCase.Client, makeObjects( ...
                ["extra.txt", "keep.txt", "locked/inner.txt"], [1, 3, 3], ["", future, future]));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, ...
                "my-bucket", Delete=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:UnreadableFolder');

            testCase.verifyEqual(actions.Path, ["extra.txt"; "keep.txt"; "locked/inner.txt"]);
            testCase.verifyEqual(actions.Status, ["skipped"; ""; "skipped"]);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2, 'No DELETE may be sent.');
        end

        function testSyncToBucketDeletesDespiteExcludedUnreadableFolder(testCase)
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "locked", "inner.txt"), "abc");
            makeUnreadable(testCase, fullfile(testCase.Folder, "locked"));
            addListing(testCase.Client, makeObjects( ...
                ["extra.txt", "keep.txt"], [1, 3], ["", "2100-01-01T00:00:00"]));
            testCase.Client.addResponse('OK', struct());

            actions = testCase.verifyWarningFree(@() ebrains.bucket.sync.toBucket(testCase.Folder, ...
                "my-bucket", Delete=true, Exclude="locked", Client=testCase.Client, Verbose=false));

            testCase.verifyEqual(actions.Status, ["done"; ""]);
        end

        function testSyncToBucketByChecksumUploadsChangedContentOnly(testCase)
            writeFile(fullfile(testCase.Folder, "same.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "edited.txt"), "xyz");
            % Uploaded before the files were written, so only the checksum
            % can tell that same.txt is unchanged
            past = "2000-01-01T00:00:00";
            md5OfAbc = "900150983cd24fb0d6963f7d28e17f72";
            addListing(testCase.Client, makeObjects(["same.txt", "edited.txt"], [3, 3], ...
                [past, past], [md5OfAbc, md5OfAbc]));
            addUploadUrls(testCase.Client, 1);

            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Comparison="Checksum", Uploader=recordingUploader(), ...
                Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["edited.txt"; "same.txt"]);
            testCase.verifyEqual(actions.Reason, ["checksum"; "unchanged"]);
        end

        function testSyncToBucketPrintsPlanAndProgress(testCase)
            writeFile(fullfile(testCase.Folder, "new.txt"), "abc");
            addListing(testCase.Client, makeObjects("extra.txt", 1));
            addUploadUrls(testCase.Client, 1);
            uploader = recordingUploader(); %#ok<NASGU> read by evalc below

            output = evalc(['ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ' ...
                'Uploader=uploader, Client=testCase.Client)']);

            testCase.verifySubstring(output, '1 file(s) to upload (3.00 bytes), 0 to delete, 0 unchanged.');
            testCase.verifySubstring(output, 'Use Delete=true');
            testCase.verifySubstring(output, '[1/1] Upload new.txt (3.00 bytes)');
            testCase.verifySubstring(output, 'Done: 1 copied, 0 deleted, 0 failed.');
        end

        %% fromBucket
        function testSyncFromBucketDownloadsIntoNewFolder(testCase)
            target = fullfile(testCase.Folder, "mirror");
            addListing(testCase.Client, makeObjects( ...
                ["set/a.txt", "set/sub/b.txt"], [3, 3]));
            addDownloadUrls(testCase.Client, 2);

            actions = ebrains.bucket.sync.fromBucket("my-bucket", target, Prefix="set", ...
                Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Action, ["download"; "download"]);
            testCase.verifyEqual(actions.Status, ["done"; "done"]);
            testCase.verifyEqual(fileread(fullfile(target, "sub", "b.txt")), 'abc');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/set/a.txt');
            testCase.Client.verifyRequestURL(4, '/buckets/my-bucket/set/sub/b.txt');
        end

        function testSyncFromBucketDownloadsAndDeletesOnlyIncludedFiles(testCase)
            writeFile(fullfile(testCase.Folder, "notes.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "old.nwb"), "abc");
            addListing(testCase.Client, makeObjects(["a.nwb", "sub/b.nwb", "c.dat"], [3, 3, 3]));
            addDownloadUrls(testCase.Client, 2);

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Include="*.nwb", Delete=true, Downloader=@writeAbc, ...
                Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["a.nwb"; "old.nwb"; "sub/b.nwb"]);
            testCase.verifyEqual(actions.Action, ["download"; "delete"; "download"]);
            testCase.verifyEqual(actions.Status, repmat("done", 3, 1));
            testCase.verifyFalse(isfile(fullfile(testCase.Folder, "c.dat")));
            testCase.verifyFalse(isfile(fullfile(testCase.Folder, "old.nwb")), ...
                'An included file that the bucket lacks is deleted.');
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "notes.txt")), ...
                'A file that no include pattern matches must not be deleted.');
        end

        function testSyncFromBucketRefusesDeletionsWhenIncludeMatchesNoObject(testCase)
            writeFile(fullfile(testCase.Folder, "sub-01", "a.dat"), "abc");
            addListing(testCase.Client, makeObjects("c.dat", 3));

            exception = captureError(@() ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Include="sub-01/*", Delete=true, Client=testCase.Client, Verbose=false));

            testCase.verifyEqual(string(exception.identifier), "EBRAINS:Bucket:Sync:EmptySource");
            testCase.verifySubstring(exception.message, "Include");
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "sub-01", "a.dat")));
        end

        function testSyncFromBucketAppliesExcludeAfterInclude(testCase)
            addListing(testCase.Client, makeObjects(["sub-01/a.nwb", "sub-01/b.tmp", "c.nwb"], [3, 3, 3]));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Include="sub-01/*", Exclude="*.tmp", DryRun=true, ...
                Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "sub-01/a.nwb");
            testCase.verifyEmpty(listFileNames(testCase.Folder));
        end

        function testSyncFromBucketSkipsFilesDownloadedAfterUpload(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            addListing(testCase.Client, makeObjects("a.txt", 3, "2000-01-01T00:00:00"));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Action, "none");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncFromBucketDeletesExtraneousLocalFilesWhenAsked(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "sub", "extra.txt"), "abc");
            addListing(testCase.Client, makeObjects("a.txt", 3, "2000-01-01T00:00:00"));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["a.txt"; "sub/extra.txt"]);
            testCase.verifyEqual(actions.Status, [""; "done"]);
            testCase.verifyFalse(isfile(fullfile(testCase.Folder, "sub", "extra.txt")));
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "a.txt")));
        end

        function testSyncFromBucketNeverDownloadsTransferLeftovers(testCase)
            writeFile(fullfile(testCase.Folder, "b.dat.q7.sync-part"), "partial");
            % An object a user gave such a name on purpose is left out as well
            addListing(testCase.Client, makeObjects( ...
                ["a.dat", "report.sync-part", "big.dat.multipart_manifest.json"], [3, 3, 2]));
            addDownloadUrls(testCase.Client, 1);

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Delete=true, Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "a.dat");
            testCase.verifyEqual(actions.Status, "done");
            testCase.verifyEqual(listFileNames(testCase.Folder), ["a.dat", "b.dat.q7.sync-part"]);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3, ...
                'The two pages of the listing and one download URL are requested.');
        end

        function testSyncFromBucketLinkedFolderHoldsBackDeletions(testCase)
            % A deletion below the link would delete the file it points to
            outside = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            writeFile(fullfile(outside, "elsewhere.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "extra.txt"), "abc");
            makeFolderLink(testCase, outside, fullfile(testCase.Folder, "link"));
            addListing(testCase.Client, makeObjects("a.txt", 3, "2000-01-01T00:00:00"));

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.fromBucket("my-bucket", ...
                testCase.Folder, Delete=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:LinkedFolder');

            testCase.verifyEqual(actions.Path, ["a.txt"; "extra.txt"]);
            testCase.verifyEqual(actions.Status, [""; "skipped"]);
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "extra.txt")));
            testCase.verifyTrue(isfile(fullfile(outside, "elsewhere.txt")));
        end

        function testSyncFromBucketRefusesObjectsBelowLinkedFolder(testCase)
            % The files of a linked folder are stored elsewhere and are not
            % synced, and neither are the objects named below it: a download
            % would write through the link, outside the synced folder. The
            % object fails its row, as one whose local path is a folder does,
            % and the other objects are downloaded.
            outside = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            makeFolderLink(testCase, outside, fullfile(testCase.Folder, "link"));
            addListing(testCase.Client, makeObjects(["a.txt", "link/x.txt"], [3, 3]));
            addDownloadUrls(testCase.Client, 1);

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.fromBucket("my-bucket", ...
                testCase.Folder, Downloader=@writeAbc, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:LinkedFolder');

            testCase.verifyEqual(actions.Path, ["a.txt"; "link/x.txt"]);
            testCase.verifyEqual(actions.Status, ["done"; "failed"]);
            testCase.verifySubstring(actions.Message(2), "is a symbolic link");
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "a.txt")));
            testCase.verifyFalse(isfile(fullfile(outside, "x.txt")), ...
                'Nothing is written through the link.');
        end

        function testSyncFromBucketGivesDownloadsTheTimeOfTheirObject(testCase)
            % With the time of its object, the file is unchanged to a sync
            % back to the bucket
            testCase.assumeTrue(usejava('jvm'), 'The time of a file is set through Java.');
            uploadTime = "2001-02-03T04:05:06";
            addListing(testCase.Client, makeObjects("a.txt", 3, uploadTime));
            addDownloadUrls(testCase.Client, 1);

            ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            files = ebrains.bucket.sync.internal.listLocalFiles(testCase.Folder);
            testCase.verifyEqual(files.ModifiedTime, datetime(2001, 2, 3, 4, 5, 6, 'TimeZone', 'UTC'));

            testCase.Client.reset();
            addListing(testCase.Client, makeObjects("a.txt", 3, uploadTime));
            actions = ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Client=testCase.Client, Verbose=false);
            testCase.verifyEqual(actions.Action, "none");
        end

        function testSyncFromBucketKeepsLocalFileWhoseNameDiffersInCase(testCase)
            % On a file system that ignores case, the download of Data.txt
            % writes into data.txt, which must then not be deleted as a
            % file the bucket does not have
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "data.txt"), "ab");
            addListing(testCase.Client, makeObjects("Data.txt", 3, "2000-01-01T00:00:00"));
            addDownloadUrls(testCase.Client, 1);

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Delete=true, Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, "Data.txt");
            testCase.verifyEqual(actions.Action, "download");
            testCase.verifyEqual(actions.Status, "done");
            testCase.verifyEqual(fileread(fullfile(testCase.Folder, "data.txt")), 'abc');
        end

        function testSyncFromBucketLeavesOutObjectsThatDifferOnlyInCase(testCase)
            % Both would be downloaded into the same file. The local file
            % gives the sync a name to probe the file system with.
            assumeCaseInsensitive(testCase);
            writeFile(fullfile(testCase.Folder, "local.txt"), "abc");
            addListing(testCase.Client, makeObjects(["A.txt", "a.txt"], [3, 3]));
            addDownloadUrls(testCase.Client, 1);

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.fromBucket("my-bucket", ...
                testCase.Folder, Downloader=@writeAbc, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:CaseCollision');

            testCase.verifyEqual(actions.Path, ["A.txt"; "local.txt"]);
            testCase.verifyEqual(actions.Action, ["download"; "none"]);
        end

        function testSyncFromBucketReportsDownloadOfWrongSizeAndKeepsTheFile(testCase)
            % The object was replaced between the listing and the download.
            % The local file must be as it was, and the temporary file of
            % the download must not remain next to it.
            writeFile(fullfile(testCase.Folder, "a.txt"), "previous");
            addListing(testCase.Client, makeObjects("a.txt", 10, "2100-01-01T00:00:00"));
            addDownloadUrls(testCase.Client, 1);
            warningState = warning('off', 'EBRAINS:Bucket:Sync:Incomplete');
            testCase.addTeardown(@() warning(warningState));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Downloader=@writeAbc, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Status, "failed");
            testCase.verifySubstring(char(actions.Message), 'has 3 bytes, where the object has 10');
            testCase.verifyEqual(fileread(fullfile(testCase.Folder, "a.txt")), 'previous');
            testCase.verifyEqual(listFileNames(testCase.Folder), "a.txt");
        end

        function testSyncFromBucketRefusesObjectWhoseLocalPathIsAFolder(testCase)
            % The object "results" is not recognised as a folder, since no
            % object below it is listed. Downloading it would put the file
            % inside the local folder of that name, so the row fails before
            % any request, and the failure holds back the deletion of the
            % file in that folder.
            writeFile(fullfile(testCase.Folder, "results", "keep.txt"), "abc");
            addListing(testCase.Client, makeObjects("results", 3, "2000-01-01T00:00:00"));
            addDownloadUrls(testCase.Client, 1);

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.fromBucket("my-bucket", ...
                testCase.Folder, Delete=true, Downloader=@writeAbc, Client=testCase.Client, ...
                Verbose=false), 'EBRAINS:Bucket:Sync:Incomplete');

            testCase.verifyEqual(actions.Path, ["results"; "results/keep.txt"]);
            testCase.verifyEqual(actions.Status, ["failed"; "skipped"]);
            testCase.verifySubstring(char(actions.Message(1)), 'is a folder');
            testCase.verifyEqual(listFileNames(fullfile(testCase.Folder, "results")), "keep.txt");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncFromBucketRefusesToDeleteANameWithWildcards(testCase)
            % delete expands "*" and "?" to other files, so such a file is
            % left and reported rather than risk the others.
            testCase.assumeFalse(ispc, 'Windows does not allow "*" in a file name.');
            writeFile(fullfile(testCase.Folder, "notes*.md"), "abc");
            writeFile(fullfile(testCase.Folder, "notes-final.md"), "abc");
            addListing(testCase.Client, makeObjects("notes-final.md", 3, "2000-01-01T00:00:00"));
            warningState = warning('off', 'EBRAINS:Bucket:Sync:Incomplete');
            testCase.addTeardown(@() warning(warningState));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["notes*.md"; "notes-final.md"]);
            testCase.verifyEqual(actions.Status(1), "failed");
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "notes-final.md")));
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "notes*.md")));
        end

        function testSyncFromBucketMatchesExcludesWithoutCaseLikeNames(testCase)
            % On a folder that ignores case, an object whose name differs
            % only in case from an excluded local file must not be
            % downloaded over it.
            assumeCaseInsensitive(testCase)
            writeFile(fullfile(testCase.Folder, "cache.tmp"), "local");
            addListing(testCase.Client, makeObjects("cache.TMP", 6, "2100-01-01T00:00:00"));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Exclude="*.tmp", Client=testCase.Client, Verbose=false);

            testCase.verifyEmpty(actions);
            testCase.verifyEqual(fileread(fullfile(testCase.Folder, "cache.tmp")), 'local');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testSyncFromBucketRefusesToDeleteBelowAFolderWithWildcards(testCase)
            % delete expands "*" in a folder name as well as in a file name.
            testCase.assumeFalse(ispc, 'Windows does not allow "*" in a folder name.');
            writeFile(fullfile(testCase.Folder, "run*", "a.txt"), "abc");
            writeFile(fullfile(testCase.Folder, "keep.txt"), "abc");
            addListing(testCase.Client, makeObjects("keep.txt", 3, "2000-01-01T00:00:00"));
            warningState = warning('off', 'EBRAINS:Bucket:Sync:Incomplete');
            testCase.addTeardown(@() warning(warningState));

            actions = ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Delete=true, Client=testCase.Client, Verbose=false);

            testCase.verifyEqual(actions.Path, ["keep.txt"; "run*/a.txt"]);
            testCase.verifyEqual(actions.Status(2), "failed");
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "run*", "a.txt")));
        end

        function testSyncToBucketChecksumLeavesOutAFileItCannotRead(testCase)
            % One unreadable file must not stop the sync: it is judged by
            % size and time, with a warning, like a file without a checksum.
            unreadableFile = fullfile(testCase.Folder, "locked.txt");
            writeFile(unreadableFile, "abc");
            writeFile(fullfile(testCase.Folder, "same.txt"), "abc");
            makeFileUnreadable(testCase, unreadableFile)
            md5OfAbc = "900150983cd24fb0d6963f7d28e17f72";
            past = "2000-01-01T00:00:00";
            addListing(testCase.Client, makeObjects(["locked.txt", "same.txt"], [3, 3], ...
                [past, past], [md5OfAbc, md5OfAbc]));
            addUploadUrls(testCase.Client, 1);

            actions = testCase.verifyWarning(@() ebrains.bucket.sync.toBucket(testCase.Folder, "my-bucket", ...
                Comparison="Checksum", Uploader=recordingUploader(), ...
                Client=testCase.Client, Verbose=false), 'EBRAINS:Bucket:Sync:ChecksumUnavailable');

            testCase.verifyEqual(actions.Path, ["locked.txt"; "same.txt"]);
            testCase.verifyEqual(actions.Reason, ["newer"; "unchanged"]);
            testCase.verifyEqual(actions.Status, ["done"; ""]);
        end

        function testSyncFromBucketRefusesToEmptyFolderFromEmptyPrefix(testCase)
            writeFile(fullfile(testCase.Folder, "a.txt"), "abc");
            addListing(testCase.Client, makeObjects(string.empty));

            testCase.verifyError(@() ebrains.bucket.sync.fromBucket("my-bucket", testCase.Folder, ...
                Prefix="typo", Delete=true, Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:EmptySource');
            testCase.verifyTrue(isfile(fullfile(testCase.Folder, "a.txt")));
        end

        function testSyncFromBucketRejectsFileAsTarget(testCase)
            filePath = fullfile(testCase.Folder, "a.txt");
            writeFile(filePath, "abc");

            testCase.verifyError(@() ebrains.bucket.sync.fromBucket("my-bucket", filePath, ...
                Client=testCase.Client, Verbose=false), ...
                'EBRAINS:Bucket:Sync:TargetIsFile');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end
    end
end

function files = makeFiles(paths, bytes, modifiedTimes, hashes)
% makeFiles - File table with unknown times and checksums unless given
    arguments
        paths string
        bytes double
        modifiedTimes datetime = NaT(numel(paths), 1)
        hashes string = strings(numel(paths), 1)
    end
    files = ebrains.bucket.sync.internal.makeFileTable(paths, bytes, modifiedTimes, hashes);
end

function page = makeObjects(names, bytes, lastModified, hashes)
% makeObjects - Listing page with the fields the Data Proxy reports per object
%
%   An empty JSON array decodes to [], and the page keeps that shape.

    arguments
        names string
        bytes double = zeros(size(names))
        lastModified string = repmat("", size(names))
        hashes string = repmat("", size(names))
    end

    if isempty(names)
        page = struct('objects', []);
        return
    end
    page = struct('objects', struct( ...
        'name', cellstr(reshape(names, [], 1)), ...
        'bytes', num2cell(reshape(bytes, [], 1)), ...
        'last_modified', cellstr(reshape(lastModified, [], 1)), ...
        'hash', cellstr(reshape(hashes, [], 1)), ...
        'content_type', 'application/octet-stream'));
end

function addListing(client, page)
% addListing - Queue the single page of a listing, and the empty page that ends it
%
%   The sync lists until an empty page comes back rather than stop at the
%   object count of the bucket stat, so no stat is requested.
    client.addResponse('OK', page);
    client.addResponse('OK', struct('objects', []));
end

function addUploadUrls(client, count)
    for i = 1:count
        client.addResponse('OK', struct('url', sprintf('https://store.example.org/upload?sig=%d', i)));
    end
end

function addDownloadUrls(client, count)
    for i = 1:count
        client.addResponse('OK', struct('url', sprintf('https://store.example.org/download?sig=%d', i)));
    end
end

function [uploader, getUploads] = recordingUploader()
% recordingUploader - Uploader that accepts every file and records which
%
%   The record is a containers.Map, a handle, so the anonymous functions
%   share it.
    record = containers.Map('KeyType', 'double', 'ValueType', 'any');
    uploader = @(source, varargin) recordUpload(record, source);
    getUploads = @() reshape(string(values(record)), [], 1);
end

function [wasSuccess, response] = recordUpload(record, source)
    record(record.Count + 1) = string(source);
    wasSuccess = true;
    response = matlab.net.http.ResponseMessage(matlab.net.http.StatusCode.OK);
end

function [downloader, getTarget] = recordingFailedDownloader()
% recordingFailedDownloader - Downloader that records the file it was given and fails
%
%   The record is a containers.Map, a handle, so the anonymous functions
%   share it.
    record = containers.Map('KeyType', 'double', 'ValueType', 'any');
    downloader = @(target, varargin) recordAndFail(record, target);
    getTarget = @() string(record(1));
end

function recordAndFail(record, target)
    record(1) = string(target); %#ok<NASGU> read through the handle by getTarget
    error('SyncTest:DownloadInterrupted', 'The download was interrupted.')
end

function [downloader, getReceivedFile] = receivingFailedDownloader()
% receivingFailedDownloader - Downloader that receives the file as webprogress.download does, then fails
%
%   The file is received in tempname(folder of the target) + the
%   TemporarySuffix it is given, as ebrains.external.webprogress.download
%   receives it, and is left there, as a MATLAB process killed during
%   the download leaves it. The record is a containers.Map, a handle, so
%   the anonymous functions share it.
    record = containers.Map('KeyType', 'double', 'ValueType', 'any');
    downloader = @(target, url, varargin) receiveAndFail(record, target, varargin);
    getReceivedFile = @() string(record(1));
end

function receiveAndFail(record, target, nameValues)
    suffix = namedValue(nameValues, "TemporarySuffix");
    receivedFile = string(tempname(fileparts(target))) + suffix;
    writeFile(receivedFile, "partial");
    record(1) = receivedFile; %#ok<NASGU> read through the handle by getReceivedFile
    error('SyncTest:DownloadInterrupted', 'The download was interrupted.')
end

function value = namedValue(nameValues, name)
% namedValue - The value that follows name in a list of name-value arguments
    for i = 1:2:numel(nameValues)
        if string(nameValues{i}) == name
            value = nameValues{i + 1};
            return
        end
    end
    error('SyncTest:NameNotGiven', 'No argument named "%s" was given.', name)
end

function writeAbc(target, varargin)
% writeAbc - Downloader that writes three bytes to the target
    writeFile(target, "abc");
end

function writeFile(filePath, content)
% writeFile - Write text without a trailing newline, creating folders as needed
    folder = fileparts(filePath);
    if ~isfolder(folder)
        mkdir(folder)
    end
    fileID = fopen(filePath, "w");
    fwrite(fileID, char(content));
    fclose(fileID);
end

function makeUnreadable(testCase, folder)
% makeUnreadable - Take away the permission to read a folder until the test ends
%
%   The test is filtered where that has no effect: on Windows, which has
%   no chmod, and for a user who can read any folder, such as root.
    testCase.assumeFalse(ispc, 'Folder permissions are set with chmod, which Windows does not have.');
    [status, output] = system("chmod 000 '" + folder + "'");
    testCase.assertEqual(status, 0, output);
    testCase.addTeardown(@() system("chmod 755 '" + folder + "'"));
    testCase.assumeEmpty(dir(folder), 'This user can read a folder without read permission.');
end

function exception = captureError(fcn)
% captureError - The error a function raises, or an error when it raises none
    exception = MException.empty;
    try
        fcn();
    catch exception
    end
    assert(~isempty(exception), 'The function raised no error.')
end

function makeFolderLink(testCase, target, linkPath)
% makeFolderLink - Create a symbolic link to a folder, which the sync finds through MATLAB or Java
    testCase.assumeFalse(ispc, 'Symbolic links are created with ln, which Windows does not have.');
    testCase.assumeTrue(~isMATLABReleaseOlderThan("R2024b") || usejava('jvm'), ...
        'Before R2024b, linked folders are found through Java.');
    folder = fileparts(linkPath);
    if ~isfolder(folder)
        mkdir(folder)
    end
    [status, output] = system("ln -s '" + target + "' '" + linkPath + "'");
    testCase.assertEqual(status, 0, output);
end

function makeFileUnreadable(testCase, filePath)
% makeFileUnreadable - Take away the permission to read a file until the test ends
%
%   Filtered where that has no effect, as makeUnreadable is.
    testCase.assumeFalse(ispc, 'File permissions are set with chmod, which Windows does not have.');
    [status, output] = system("chmod 000 '" + filePath + "'");
    testCase.assertEqual(status, 0, output);
    testCase.addTeardown(@() system("chmod 644 '" + filePath + "'"));
    fileID = fopen(filePath, "r");
    if fileID ~= -1
        fclose(fileID);
    end
    testCase.assumeEqual(fileID, -1, 'This user can read a file without read permission.');
end

function assumeCaseInsensitive(testCase)
% assumeCaseInsensitive - Filter the test unless the test folder ignores the case of names
    probeFile = fullfile(testCase.Folder, "case-probe");
    writeFile(probeFile, "");
    isInsensitive = isfile(fullfile(testCase.Folder, "CASE-PROBE"));
    delete(probeFile)
    testCase.assumeTrue(isInsensitive, 'The file system of the test folder tells names apart by case.');
end

function fileNames = listFileNames(folder)
% listFileNames - Names of the files directly in a folder, as a string row
    listing = dir(folder);
    fileNames = string({listing(~[listing.isdir]).name});
end

function value = ifThen(condition, valueIfTrue, valueIfFalse)
    if condition
        value = valueIfTrue;
    else
        value = valueIfFalse;
    end
end
