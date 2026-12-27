classdef BucketFunctionsTest < matlab.unittest.TestCase
    % BucketFunctionsTest - Unit tests for the functions of the ebrains.bucket namespace
    %
    % Every function receives a MockBucketsClient through its Client
    % option, so no request reaches the Data Proxy. The mock answers the
    % requests in the order the responses were queued, so response k is
    % the reply to request k. Page fixtures are column struct arrays, the
    % shape jsondecode gives a JSON array.

    properties
        Client ebrains.mocks.MockBucketsClient
        % Folder of the manifests of multipart uploads, so that no test
        % writes into the preferences folder of the user
        ResumeFolder (1,1) string
    end

    properties (Constant)
        % PartSize - Smallest part the object store accepts, which keeps the files of the tests small
        PartSize = 5*2^20

        % FileSize - Three parts: two of PartSize and a last one of 1 MiB
        FileSize = 2*5*2^20 + 2^20
    end

    properties (TestParameter)
        % Object names that could place the downloaded file outside the
        % target folder of getBucketObject
        UnsafeObjectName = struct( ...
            "ParentSegment", "../x.txt", ...
            "ParentSegmentWithFolder", "../newdir/x.txt", ...
            "ParentSegmentsBelowFolder", "a/../../x.txt", ...
            "BackslashParentSegments", "a\..\..\x.txt", ...
            "WindowsDrive", "C:/x.txt")

        % Object names that place the file at a/b.txt below the target
        % folder; a leading "/" is ignored, as everywhere in the namespace
        NestedObjectName = struct( ...
            "NestedName", "a/b.txt", ...
            "LeadingSlash", "/a/b.txt")

        % The functions that ask the proxy to rename or copy an object.
        % Both list the source, then the target unless Overwrite is true,
        % and send the request only when the source is there and the
        % target is free.
        moveFunction = struct( ...
            "renameObject", @ebrains.bucket.renameObject, ...
            "copyObject", @ebrains.bucket.copyObject)
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.Client = ebrains.mocks.MockBucketsClient();
        end

        function createResumeFolder(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.ResumeFolder = fullfile(folderFixture.Folder, "multipart-uploads");
        end

        function keepRegistryInTestFolder(testCase)
        % createVirtualBucket records the folder in the registry of the
        % user, which the test keeps in a folder of its own
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.applyFixture(ebrains.test.fixtures.EnvironmentVariableFixture( ...
                "EBRAINS_BUCKET_SYNC_CONFIG_DIR", fullfile(folderFixture.Folder, "config")));
        end
    end

    properties (TestParameter)
        % Shifts of the modification time of a changed file: a newer time,
        % as an edit gives, and an older one, as a copy that keeps the
        % time of its original gives
        timeShiftSeconds = struct("Newer", 3600, "Older", -3600)
    end

    methods (Test)
        %% getBucketSize / getObjectCount
        function testGetBucketSizeReturnsBytesOfStat(testCase)
            testCase.Client.addResponse('OK', makeStat(3, 4096));

            bucketSizeBytes = ebrains.bucket.getBucketSize("my-bucket", Client=testCase.Client);

            testCase.verifyEqual(bucketSizeBytes, 4096);
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/stat');
        end

        function testGetObjectCountReturnsCountOfStat(testCase)
            testCase.Client.addResponse('OK', makeStat(3, 4096));

            n = ebrains.bucket.getObjectCount("my-bucket", Client=testCase.Client);

            testCase.verifyEqual(n, 3);
        end

        %% listBucketObjects
        function testListBucketObjectsJoinsPages(testCase)
            testCase.Client.addResponse('OK', makeStat(3, 4096));
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage("c.txt"));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            testCase.verifyEqual({objects.name}, {'a.txt', 'b.txt', 'c.txt'});
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testListBucketObjectsFirstPageHasNoMarker(testCase)
            testCase.Client.addResponse('OK', makeStat(1, 10));
            testCase.Client.addResponse('OK', makePage("a.txt"));

            ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            firstPageRequest = testCase.Client.getRequest(2);
            testCase.verifyFalse(contains(char(firstPageRequest.URL.EncodedURI), 'marker='));
            testCase.Client.verifyRequestURL(2, 'limit=10000');
        end

        function testListBucketObjectsNextPageStartsAfterLastObject(testCase)
            testCase.Client.addResponse('OK', makeStat(3, 4096));
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage("c.txt"));

            ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            testCase.Client.verifyRequestURL(3, 'marker=b.txt');
        end

        function testListBucketObjectsShortPageDoesNotEndListing(testCase)
            % The Data Proxy may return fewer objects than the limit before
            % the last page, so the reported count decides when to stop.
            testCase.Client.addResponse('OK', makeStat(3, 4096));
            testCase.Client.addResponse('OK', makePage("a.txt"));
            testCase.Client.addResponse('OK', makePage("b.txt"));
            testCase.Client.addResponse('OK', makePage("c.txt"));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            testCase.verifyNumElements(objects, 3);
        end

        function testListBucketObjectsEmptyPageEndsListing(testCase)
            % An overstated count must not make the listing loop forever.
            testCase.Client.addResponse('OK', makeStat(5, 4096));
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            testCase.verifyNumElements(objects, 2);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testListBucketObjectsCompleteListsUntilAnEmptyPageWithoutStat(testCase)
            % The object count of the stat can lag behind, so a caller
            % that must not miss an object lists until a page is empty.
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage("c.txt"));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Complete=true, Client=testCase.Client);

            testCase.verifyEqual({objects.name}, {'a.txt', 'b.txt', 'c.txt'});
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
            testCase.verifyFalse(contains(char(testCase.Client.getRequest(1).URL.EncodedURI), '/stat'));
            testCase.Client.verifyRequestURL(3, 'marker=c.txt');
        end

        function testListBucketObjectsEmptyBucket(testCase)
            testCase.Client.addResponse('OK', makeStat(0, 0));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client);

            testCase.verifyEmpty(objects);
            testCase.verifyClass(objects, 'struct');
        end

        function testListBucketObjectsEmptyPrefixReturnsAnEmptyStructArray(testCase)
            % With a prefix the listing ends on the first empty page, which
            % is also its only page when no object has the prefix.
            testCase.Client.addResponse('OK', makeStat(3, 30));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", Prefix="none/", Client=testCase.Client);

            testCase.verifyEmpty(objects);
            testCase.verifyClass(objects, 'struct');
        end

        function testListBucketObjectsReportsProgressPerPage(testCase)
            testCase.Client.addResponse('OK', makeStat(3, 0));
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage("c.txt"));
            [recordProgress, getReports] = progressRecorder();

            ebrains.bucket.listBucketObjects("my-bucket", PageSize=2, ...
                ProgressFcn=recordProgress, Client=testCase.Client);

            testCase.verifyEqual(getReports(), [2, 3; 3, 3]);
            testCase.Client.verifyRequestURL(2, 'limit=2');
        end

        function testListBucketObjectsSendsPrefix(testCase)
            testCase.Client.addResponse('OK', makeStat(5, 4096));
            testCase.Client.addResponse('OK', makePage(["set-a/x.txt", "set-a/y.txt"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", ...
                Prefix="set-a/", Client=testCase.Client);

            testCase.verifyNumElements(objects, 2);
            testCase.Client.verifyRequestURL(2, 'prefix=set-a');
            testCase.Client.verifyRequestURL(3, 'prefix=set-a');
            testCase.Client.verifyRequestURL(3, 'marker=set-a');
        end

        function testListBucketObjectsStatErrorPropagates(testCase)
            testCase.Client.addResponse('NotFound', 'Bucket not found');
            testCase.verifyError(...
                @() ebrains.bucket.listBucketObjects("my-bucket", Client=testCase.Client), ...
                'EBRAINS:Bucket:getBucketStat:NotFound');
        end

        function testListBucketObjectsStartsAfterTheGivenObject(testCase)
            % The object count covers the objects before the start too, so
            % the listing ends on an empty page.
            testCase.Client.addResponse('OK', makeStat(4, 4096));
            testCase.Client.addResponse('OK', makePage(["c.txt", "d.txt"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            objects = ebrains.bucket.listBucketObjects("my-bucket", ...
                StartAfter="b.txt", Client=testCase.Client);

            testCase.verifyEqual({objects.name}, {'c.txt', 'd.txt'});
            testCase.Client.verifyRequestURL(2, 'marker=b.txt');
            testCase.Client.verifyRequestURL(3, 'marker=d.txt');
        end

        function testListBucketObjectsHalvesAPageThatTimesOut(testCase)
            % The page is asked for again from the same marker, and the
            % pages after it keep the size that was answered in time.
            timeouts = struct( ...
                "Gateway", @() testCase.Client.addResponse('GatewayTimeout', ''), ...
                "Client", @() testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out')));
            for name = string(fieldnames(timeouts))'
                testCase.Client.reset();
                testCase.Client.addResponse('OK', makePage("a.txt"));
                timeouts.(name)();
                timeouts.(name)();
                testCase.Client.addResponse('OK', makePage("b.txt"));
                testCase.Client.addResponse('OK', makePage(string.empty));

                objects = ebrains.bucket.listBucketObjects("my-bucket", Complete=true, ...
                    PageSize=999, Client=testCase.Client);

                testCase.verifyEqual({objects.name}, {'a.txt', 'b.txt'}, name);
                [limits, markers] = listingQueries(testCase.Client);
                testCase.verifyEqual(limits, [999, 999, 500, 250, 250], name);
                testCase.verifyEqual(markers, ["", "a.txt", "a.txt", "a.txt", "b.txt"], name);
            end
        end

        function testListBucketObjectsReducesALargePageFromWhatTheProxyServes(testCase)
            % data-proxy.ebrains.eu returned 1000 objects for a limit of
            % 10000 and for one of 1500 (2026-12-25), so half of a limit
            % above 1000 would ask for the page that timed out.
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addResponse('OK', makePage("a.txt"));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.listBucketObjects("my-bucket", Complete=true, Client=testCase.Client);

            testCase.verifyEqual(listingQueries(testCase.Client), [10000, 500, 500]);
        end

        function testListBucketObjectsReducesPagesDownToAMinimum(testCase)
            % A page that cannot be reduced is repeated once, as any read
            % is. With no page received there is nothing to keep, so the
            % error is the one of the request.
            testCase.Client.RetryDelay = 0;
            for i = 1:4
                testCase.Client.addResponse('GatewayTimeout', '');
            end

            exception = captureError(@() ebrains.bucket.listBucketObjects("my-bucket", ...
                Complete=true, PageSize=150, Client=testCase.Client));

            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:listObjects:GatewayTimeout');
            testCase.verifyClass(exception, "MException");
            testCase.verifyEqual(listingQueries(testCase.Client), [150, 100, 100]);
        end

        function testListBucketObjectsKeepsAPageSizeBelowTheMinimum(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.listBucketObjects("my-bucket", Complete=true, PageSize=50, Client=testCase.Client);

            testCase.verifyEqual(listingQueries(testCase.Client), [50, 50]);
        end

        function testListBucketObjectsErrorHoldsTheObjectsListedBeforeIt(testCase)
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage("100% c.txt"));
            testCase.Client.addResponse('Forbidden', 'token expired');

            exception = captureError(@() ebrains.bucket.listBucketObjects("my-bucket", ...
                Complete=true, PageSize=1000, Client=testCase.Client));

            testCase.assertClass(exception, "ebrains.bucket.IncompleteListingException");
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:listObjects:Forbidden');
            testCase.verifyEqual({exception.ObjectList.name}, {'a.txt', 'b.txt', '100% c.txt'});
            testCase.verifySubstring(exception.message, 'token expired');
            testCase.verifySubstring(exception.message, 'StartAfter="100% c.txt"');
            testCase.verifySubstring(exception.RequestError.message, 'token expired');
            testCase.verifyFalse(contains(exception.RequestError.message, "StartAfter"));
            % Only a timeout makes the pages smaller
            testCase.verifyEqual(listingQueries(testCase.Client), [1000, 1000, 1000]);
        end

        function testListBucketObjectsTimeoutAfterAPageHoldsTheObjectsListed(testCase)
            % The page after the first is reduced to the minimum and
            % repeated once there, and still times out
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('OK', makePage("a.txt"));
            for i = 1:3
                testCase.Client.addResponse('GatewayTimeout', '');
            end

            exception = captureError(@() ebrains.bucket.listBucketObjects("my-bucket", ...
                Complete=true, PageSize=150, Client=testCase.Client));

            testCase.assertClass(exception, "ebrains.bucket.IncompleteListingException");
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:listObjects:GatewayTimeout');
            testCase.verifyEqual({exception.ObjectList.name}, {'a.txt'});
            testCase.verifyClass(exception.RequestError, "MException");
            testCase.verifyEqual(exception.RequestError.identifier, 'EBRAINS:Bucket:listObjects:GatewayTimeout');
            [limits, markers] = listingQueries(testCase.Client);
            testCase.verifyEqual(limits, [150, 150, 100, 100]);
            testCase.verifyEqual(markers, ["", "a.txt", "a.txt", "a.txt"]);
        end

        function testListBucketObjectsReportsProgressAfterATimeout(testCase)
            % The count is unchanged after a timeout. The call is what
            % lets a caller cancel a listing whose requests time out.
            testCase.Client.addResponse('OK', makePage("a.txt"));
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addResponse('OK', makePage(string.empty));
            [recordProgress, getReports] = progressRecorder();

            ebrains.bucket.listBucketObjects("my-bucket", Complete=true, PageSize=1000, ...
                ProgressFcn=recordProgress, Client=testCase.Client);

            reports = getReports();
            testCase.verifyEqual(reports(:, 1), [1; 1; 1]);
        end

        function testListBucketObjectsProgressErrorAfterATimeoutIsKept(testCase)
            % The error is that of ProgressFcn, not an incomplete listing
            testCase.Client.addResponse('OK', makePage("a.txt"));
            testCase.Client.addResponse('GatewayTimeout', '');
            numCalls = 0;
            function cancelAtSecondCall(~, ~)
                numCalls = numCalls + 1;
                if numCalls == 2
                    error('EBRAINS:Bucket:ListingCancelled', 'The listing of the bucket was cancelled.')
                end
            end

            exception = captureError(@() ebrains.bucket.listBucketObjects("my-bucket", Complete=true, ...
                PageSize=1000, ProgressFcn=@cancelAtSecondCall, Client=testCase.Client));

            testCase.verifyClass(exception, "MException");
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:ListingCancelled');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testListBucketObjectsStartAfterKeepsThePrefix(testCase)
            testCase.Client.addResponse('OK', makeStat(4, 4096));
            testCase.Client.addResponse('OK', makePage("set/c.txt"));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.listBucketObjects("my-bucket", Prefix="set/", ...
                StartAfter="set/b.txt", Client=testCase.Client);

            query = testCase.Client.getRequest(2).URL.Query;
            names = string({query.Name});
            testCase.verifyEqual(string(query(names == "prefix").Value), "set/");
            testCase.verifyEqual(string(query(names == "marker").Value), "set/b.txt");
        end

        %% renameObject and copyObject
        % Both functions list the source name and the target name before
        % the request, so the proxy is never asked to rename or copy what
        % it would only report on by mail. The listing of a file name also
        % returns longer names, which must not count as the object.
        function testRenameObjectIgnoresLeadingSlashes(testCase)
            testCase.Client.addResponse('OK', makePage("old.txt"));      % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                 % the rename is accepted

            ebrains.bucket.renameObject("my-bucket", "/old.txt", "/sub/new.txt", Client=testCase.Client);

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket?prefix=old.txt');
            testCase.Client.verifyRequestURL(2, '/buckets/my-bucket?prefix=sub/new.txt');
            testCase.Client.verifyRequestMethod(3, 'PATCH');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/old.txt?');
            testCase.verifyEqual(testCase.Client.getRequestPayload(3), ...
                '{"rename":{"target_name":"sub/new.txt"}}');
        end

        function testRenameObjectErrorPropagates(testCase)
            testCase.Client.addResponse('OK', makePage("old.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'invalid'));   % the rename is refused
            testCase.verifyError(...
                @() ebrains.bucket.renameObject("my-bucket", "old.txt", "new.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:renameObject:UnprocessableEntity');
        end

        function testCopyObjectIgnoresLeadingSlashes(testCase)
            testCase.Client.addResponse('OK', makePage("old.txt"));      % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                 % the copy is accepted

            ebrains.bucket.copyObject("my-bucket", "/old.txt", "/sub/new.txt", Client=testCase.Client);

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket?prefix=old.txt');
            testCase.Client.verifyRequestURL(2, '/buckets/my-bucket?prefix=sub/new.txt');
            testCase.Client.verifyRequestMethod(3, 'PUT');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/old.txt/copy?');
            testCase.Client.verifyRequestURL(3, 'name=sub/new.txt');
        end

        function testCopyObjectErrorPropagates(testCase)
            testCase.Client.addResponse('OK', makePage("old.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'invalid'));   % the copy is refused
            testCase.verifyError(...
                @() ebrains.bucket.copyObject("my-bucket", "old.txt", "new.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:copyObject:UnprocessableEntity');
        end

        function testMoveRefusesAMissingSourceWithoutARequest(testCase, moveFunction)
            testCase.Client.addResponse('OK', makePage("old.txt.bak"));   % source listing: the source is missing

            testCase.verifyError(@() moveFunction("my-bucket", "old.txt", "new.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:ObjectNotFound');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testMoveRefusesATakenTargetWithoutARequest(testCase, moveFunction)
            testCase.Client.addResponse('OK', makePage("old.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', makePage("new.txt"));   % target listing: the target is taken

            testCase.verifyError(@() moveFunction("my-bucket", "old.txt", "new.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:TargetExists');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testMoveTakesALongerNameForAFreeTarget(testCase, moveFunction)
            testCase.Client.addResponse('OK', makePage("old.txt"));       % source listing: the source exists
            testCase.Client.addResponse('OK', makePage("new.txt.bak"));   % target listing: a longer name only
            testCase.Client.addResponse('OK', struct());                  % the request is accepted

            moveFunction("my-bucket", "old.txt", "new.txt", Client=testCase.Client);

            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testMoveWithOverwriteDoesNotListTheTarget(testCase, moveFunction)
            testCase.Client.addResponse('OK', makePage("old.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', struct());              % the request is accepted

            moveFunction("my-bucket", "old.txt", "new.txt", Overwrite=true, Client=testCase.Client);

            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
            testCase.Client.verifyRequestURL(2, '/buckets/my-bucket/old.txt');
        end

        function testMoveOfAFolderCountsAnyObjectBelowIt(testCase, moveFunction)
            % A folder is present when any object is named below it; one
            % listed object is enough to tell, so the listing asks for one.
            testCase.Client.addResponse('OK', makePage("old/a.txt"));   % source listing: an object below the folder
            testCase.Client.addResponse('OK', makePage("new/b.txt"));   % target listing: an object below the folder

            testCase.verifyError(@() moveFunction("my-bucket", "old/", "new/", Client=testCase.Client), ...
                'EBRAINS:Bucket:TargetExists');
            testCase.Client.verifyRequestURL(1, 'prefix=old/');
            testCase.Client.verifyRequestURL(1, 'limit=1');
            testCase.Client.verifyRequestURL(2, 'prefix=new/');
        end

        function testMoveRefusesTheSameNameWithoutARequest(testCase, moveFunction)
            % Overwrite would skip the target check, so the names are
            % compared before anything is listed.
            testCase.verifyError(...
                @() moveFunction("my-bucket", "a.txt", "/a.txt", Overwrite=true, Client=testCase.Client), ...
                'EBRAINS:Bucket:SameName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testMoveRefusesAFolderPairedWithAnObjectName(testCase, moveFunction)
            testCase.verifyError(...
                @() moveFunction("my-bucket", "d/", "d2", Client=testCase.Client), ...
                'EBRAINS:Bucket:FolderNameMismatch');
            testCase.verifyError(...
                @() moveFunction("my-bucket", "d", "d2/", Client=testCase.Client), ...
                'EBRAINS:Bucket:FolderNameMismatch');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testMoveRefusesATargetWithinTheSourceFolder(testCase, moveFunction)
            testCase.verifyError(...
                @() moveFunction("my-bucket", "a/", "a/b/", Overwrite=true, Client=testCase.Client), ...
                'EBRAINS:Bucket:TargetWithinSource');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testMoveAllowsATargetAboveTheSourceFolder(testCase, moveFunction)
            % Moving a folder up one level flattens it, which is allowed.
            testCase.Client.addResponse('OK', makePage("a/b/x.txt"));    % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                 % the request is accepted

            moveFunction("my-bucket", "a/b/", "c/", Client=testCase.Client);

            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testRenameObjectSendsAFolderRequest(testCase)
            testCase.Client.addResponse('OK', makePage("old folder/a.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));         % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                       % the rename is accepted

            ebrains.bucket.renameObject("my-bucket", "old folder/", "new folder/", Client=testCase.Client);

            testCase.Client.verifyRequestMethod(3, 'PATCH');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/old%20folder/?');
            testCase.verifyEqual(testCase.Client.getRequestPayload(3), ...
                '{"rename":{"target_name":"new folder/"}}');
        end

        function testCopyObjectSendsAFolderRequest(testCase)
            testCase.Client.addResponse('OK', makePage("old folder/a.txt"));   % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));         % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                       % the copy is accepted

            ebrains.bucket.copyObject("my-bucket", "old folder/", "new folder/", Client=testCase.Client);

            testCase.Client.verifyRequestMethod(3, 'PUT');
            testCase.Client.verifyRequestURL(3, '/buckets/my-bucket/old%20folder%2F/copy?');
            testCase.Client.verifyRequestURL(3, 'name=new+folder/');
        end

        function testMovePassesTheMailSwitch(testCase, moveFunction)
            testCase.Client.addResponse('OK', makePage("old.txt"));      % source listing: the source exists
            testCase.Client.addResponse('OK', makePage(string.empty));   % target listing: the target is free
            testCase.Client.addResponse('OK', struct());                 % the request is accepted

            moveFunction("my-bucket", "old.txt", "new.txt", SendSuccessEmail=true, Client=testCase.Client);

            testCase.Client.verifyRequestURL(3, 'send_success_email=1');
        end

        %% deleteObject
        function testDeleteObjectIgnoresLeadingSlash(testCase)
            testCase.Client.addResponse('OK', struct());

            ebrains.bucket.deleteObject("my-bucket", "/old.txt", Client=testCase.Client);

            testCase.Client.verifyRequestMethod(1, 'DELETE');
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/old.txt');
        end

        function testDeleteObjectErrorPropagates(testCase)
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            testCase.verifyError(...
                @() ebrains.bucket.deleteObject("my-bucket", "old.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:deleteObject:NotFound');
        end

        %% getBucketObject
        function testGetBucketObjectErrorPropagatesBeforeDownload(testCase)
            testCase.Client.addResponse('NotFound', 'Object not found');
            testCase.verifyError(...
                @() ebrains.bucket.getBucketObject("my-bucket", "file.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:getDownloadUrl:NotFound');
        end

        function testGetBucketObjectRefusesNameThatLeavesTargetFolder(testCase, UnsafeObjectName)
            % The target folder sits in its own folder, so that a folder or
            % file created next to it would show up there.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFolder = fullfile(folderFixture.Folder, "target");
            mkdir(targetFolder)

            testCase.verifyError(...
                @() ebrains.bucket.getBucketObject("my-bucket", UnsafeObjectName, ...
                    TargetFolder=targetFolder, Client=testCase.Client), ...
                'EBRAINS:Bucket:UnsafeObjectName');

            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
            testCase.verifyEqual(listEntryNames(folderFixture.Folder), "target", ...
                'Nothing may be created next to the target folder.');
            testCase.verifyEmpty(listEntryNames(targetFolder));
        end

        function testGetBucketObjectAcceptsNestedNameBelowTargetFolder(testCase, NestedObjectName)
            % A missing object ends the call after downloadFile has created
            % the folders of the name, before any transfer starts.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFolder = fullfile(folderFixture.Folder, "target");
            mkdir(targetFolder)
            testCase.Client.addResponse('NotFound', 'Object not found');

            testCase.verifyError(...
                @() ebrains.bucket.getBucketObject("my-bucket", NestedObjectName, ...
                    TargetFolder=targetFolder, Client=testCase.Client), ...
                'EBRAINS:Bucket:getDownloadUrl:NotFound');

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/a/b.txt');
            testCase.verifyTrue(isfolder(fullfile(targetFolder, "a")));
            testCase.verifyEqual(listEntryNames(folderFixture.Folder), "target");
        end

        %% getFileSize
        function testGetFileSizeReturnsBytesOfExactMatch(testCase)
            % The prefix listing also returns longer names, which must not
            % be mistaken for the object.
            testCase.Client.addResponse('OK', makePage(["a.txt.bak", "a.txt"], [1, 2048]));

            fileSizeBytes = ebrains.bucket.getFileSize("my-bucket", "/a.txt", Client=testCase.Client);

            testCase.verifyEqual(fileSizeBytes, 2048);
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket?prefix=a.txt');
        end

        function testGetFileSizeMissingObject(testCase)
            testCase.Client.addResponse('OK', makePage(string.empty));
            testCase.verifyError(...
                @() ebrains.bucket.getFileSize("my-bucket", "a.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:ObjectNotFound');
        end

        function testGetFileSizeListErrorPropagates(testCase)
            testCase.Client.addResponse('NotFound', 'Bucket not found');
            testCase.verifyError(...
                @() ebrains.bucket.getFileSize("my-bucket", "a.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:listObjects:NotFound');
        end

        %% uploadFile
        function testUploadFileErrorPropagatesBeforeUpload(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            sourceFile = fullfile(folderFixture.Folder, "upload.txt");
            writelines("content", sourceFile);
            testCase.Client.addResponse('Forbidden', 'No write access');

            testCase.verifyError(...
                @() ebrains.bucket.uploadFile("my-bucket", "/file.txt", sourceFile, Client=testCase.Client), ...
                'EBRAINS:Bucket:getUploadUrl:Forbidden');
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/file.txt');
        end

        function testUploadFileReportsARefusedTransfer(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            sourceFile = fullfile(folderFixture.Folder, "upload.txt");
            writelines("content", sourceFile);
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/upload?sig=1'));
            refused = matlab.net.http.ResponseMessage(matlab.net.http.StatusLine("HTTP/1.1 403 Forbidden"), [], ...
                matlab.net.http.MessageBody('AccessDenied'));

            try
                ebrains.bucket.uploadFile("my-bucket", "file.txt", sourceFile, ...
                    Client=testCase.Client, Uploader=@(varargin) deal(false, refused));
                testCase.verifyFail('Expected uploadFile to throw');
            catch ME
                testCase.verifyEqual(ME.identifier, 'EBRAINS:Bucket:UploadFailed');
                testCase.verifySubstring(ME.message, '403 Forbidden');
                testCase.verifySubstring(ME.message, 'AccessDenied');
            end
        end

        function testUploadFileHandsTheSignedUrlToTheUploader(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            sourceFile = fullfile(folderFixture.Folder, "upload.txt");
            writelines("content", sourceFile);
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/upload?sig=1'));
            accepted = matlab.net.http.ResponseMessage(matlab.net.http.StatusCode.OK);
            uploads = {};
            uploader = @(source, url, varargin) recordUpload(source, url, varargin);
            function [wasSuccess, response] = recordUpload(source, url, nameValues)
                uploads{end+1} = {source, url, nameValues};
                wasSuccess = true;
                response = accepted;
            end

            ebrains.bucket.uploadFile("my-bucket", "sub/file.txt", sourceFile, ...
                Client=testCase.Client, Uploader=uploader);

            testCase.assertNumElements(uploads, 1);
            testCase.verifyEqual(uploads{1}{1}, sourceFile);
            testCase.verifyEqual(uploads{1}{2}, "https://store.example.org/upload?sig=1");
            testCase.verifyEqual(uploads{1}{3}{2}, "sub/file.txt"); % Filename shown in the progress display
        end

        function testUploadFileErrorHoldsNoSignedQuery(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            sourceFile = fullfile(folderFixture.Folder, "upload.txt");
            writelines("content", sourceFile);
            signedUrl = "https://store.example.org/b/file.txt?X-Amz-Signature=SECRETSIG";
            testCase.Client.addResponse('OK', struct('url', signedUrl));

            exception = captureError(...
                @() ebrains.bucket.uploadFile("my-bucket", "file.txt", sourceFile, ...
                    Client=testCase.Client, Uploader=@(source, url, varargin) failLikeHttpClient(url)));

            verifyNoSignedQuery(testCase, exception, "https://store.example.org/b/file.txt")
            testCase.verifyEqual(exception.identifier, 'MATLAB:webservices:ConnectionRefused');
        end

        function testUploadFileConnectionErrorHoldsNoSignedQuery(testCase)
            % Nothing listens on the discard port, so the default uploader
            % fails with the connection error of the HTTP client.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            sourceFile = fullfile(folderFixture.Folder, "upload.txt");
            writelines("content", sourceFile);
            testCase.Client.addResponse('OK', struct('url', 'http://127.0.0.1:9/b/file.txt?X-Amz-Signature=SECRETSIG'));

            exception = captureError(...
                @() ebrains.bucket.uploadFile("my-bucket", "file.txt", sourceFile, ...
                    Client=testCase.Client, DisplayMode="Command Window"));

            verifyNoSignedQuery(testCase, exception, "http://127.0.0.1:9/b/file.txt")
            testCase.verifyEqual(exception.identifier, 'MATLAB:webservices:ConnectionRefused');
        end

        %% uploadFile, multipart
        function testUploadFileSendsPartsAboveThreshold(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "/data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                Client=testCase.Client, Uploader=spy.asFunction());

            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/data/big.bin/multipart');
            testCase.Client.verifyRequestURL(2, '/data/big.bin/multipart/upload-1/1');
            testCase.Client.verifyRequestURL(3, '/data/big.bin/multipart/upload-1/2');
            testCase.Client.verifyRequestURL(4, '/data/big.bin/multipart/upload-1/3');
            testCase.Client.verifyRequestMethod(5, 'PUT');
            testCase.Client.verifyRequestURL(5, '/data/big.bin/multipart/upload-1');
            testCase.verifyEqual(testCase.Client.getRequestPayload(5), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.assertNumElements(spy.Calls, 3);
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [0, 1, 2]*testCase.PartSize);
            testCase.verifyEqual(cellfun(@(c) c.Options.NumBytes, spy.Calls), [testCase.PartSize, testCase.PartSize, 2^20]);
            testCase.verifyEqual(string(cellfun(@(c) c.Url, spy.Calls, UniformOutput=false)), ...
                "https://store.example.org/part/" + (1:3));
            % The manifest is removed once the object is assembled
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
            testCase.verifyEqual(listFileNames(fileparts(sourceFile)), "big.bin");
        end

        function testUploadFileRefusesPartsBelowTheSmallestTheStoreAccepts(testCase)
            sourceFile = makeSourceFile(testCase, 25);

            testCase.verifyError(@() ebrains.bucket.uploadFile("my-bucket", "big.bin", sourceFile, ...
                PartSize=2^20, Client=testCase.Client), 'MATLAB:validators:mustBeGreaterThanOrEqual');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testUploadFileInPartsRefusesMoreThanTenThousandParts(testCase)
            % Checked through the internal function, which puts no lower
            % bound on the part size, so that the file stays small
            sourceFile = makeSourceFile(testCase, 10*10000 + 1);

            testCase.verifyError(@() ebrains.bucket.internal.uploadFileInParts("my-bucket", "big.bin", sourceFile, ...
                PartSize=10, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                Client=testCase.Client), 'EBRAINS:Bucket:TooManyParts');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileSharesOneProgressMonitorBetweenParts(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                Client=testCase.Client, Uploader=spy.asFunction());

            monitors = cellfun(@(c) c.Options.ProgressMonitor, spy.Calls, UniformOutput=false);
            testCase.verifyClass(monitors{1}, 'ebrains.external.webprogress.MultipartProgressMonitor');
            testCase.verifyTrue(monitors{1} == monitors{2} && monitors{2} == monitors{3});
        end

        function testUploadFileSendsTheWholeFileAtTheThreshold(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/upload?sig=1'));
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "big.bin", sourceFile, ...
                MultipartThreshold=testCase.FileSize, Client=testCase.Client, Uploader=spy.asFunction());

            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/big.bin');
            request = testCase.Client.getRequest(1);
            testCase.verifyFalse(contains(char(request.URL.EncodedURI), 'multipart'));
            testCase.assertNumElements(spy.Calls, 1);
            testCase.verifyFalse(isfield(spy.Calls{1}.Options, 'Offset'));
        end

        function testUploadFileRetriesARefusedPartThroughANewUrl(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 4);
            spy = ebrains.mocks.SpyUploader();
            spy.Responses = { ...
                {true, ebrains.mocks.SpyUploader.accepted("etag1")}, ...
                {false, ebrains.mocks.SpyUploader.refused(503, 'SlowDown')}, ...
                {true, ebrains.mocks.SpyUploader.accepted("etag2")}, ...
                {true, ebrains.mocks.SpyUploader.accepted("etag3")}};

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                Client=testCase.Client, Uploader=spy.asFunction());

            testCase.assertNumElements(spy.Calls, 4);
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [0, 1, 1, 2]*testCase.PartSize);
            testCase.verifyEqual(string(cellfun(@(c) c.Url, spy.Calls, UniformOutput=false)), ...
                "https://store.example.org/part/" + (1:4));
            testCase.Client.verifyRequestURL(4, '/multipart/upload-1/2');
            testCase.verifyEqual(testCase.Client.getRequestPayload(6), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
        end

        function testUploadFileGivesUpAPartAfterThreeRefusals(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();
            refusal = {false, ebrains.mocks.SpyUploader.refused(503, 'SlowDown')};
            spy.Responses = {refusal, refusal, refusal};

            try
                ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                    Client=testCase.Client, Uploader=spy.asFunction());
                testCase.verifyFail('Expected uploadFile to throw');
            catch ME
                testCase.verifyEqual(ME.identifier, 'EBRAINS:Bucket:UploadFailed');
                testCase.verifySubstring(ME.message, 'part 1 of 3');
                testCase.verifySubstring(ME.message, '503');
                testCase.verifySubstring(ME.message, 'SlowDown');
            end
            testCase.verifyNumElements(spy.Calls, 3);
            % One request started the upload and one fetched a URL per attempt; none completed it
            testCase.verifyEqual(testCase.Client.getRequestCount(), 4);
            % The manifest keeps the upload id, so the next call resumes
            % from part 1. It is the only file in the resume folder: the
            % temporary file it was written through has been moved over it.
            manifestNames = listFileNames(testCase.ResumeFolder);
            testCase.assertNumElements(manifestNames, 1);
            testCase.verifyTrue(endsWith(manifestNames, ".json"));
            manifest = jsondecode(fileread(fullfile(testCase.ResumeFolder, manifestNames)));
            testCase.verifyEqual(manifest.UploadId, 'upload-1');
            testCase.verifyEmpty(manifest.PartETags);
            testCase.verifyEqual(listFileNames(fileparts(sourceFile)), "big.bin");
        end

        function testUploadFileResumesAnUnchangedFile(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            testCase.Client.reset();
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/2'));
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/3'));
            testCase.Client.addResponse('OK', struct());
            spy = ebrains.mocks.SpyUploader();
            completedBytesAtFirstCall = [];
            uploader = @(file, url, varargin) recordCompletedBytes(file, url, varargin{:});
            function [wasSuccess, response] = recordCompletedBytes(file, url, varargin)
                if isempty(completedBytesAtFirstCall)
                    options = struct(varargin{:});
                    completedBytesAtFirstCall = options.ProgressMonitor.CompletedBytes;
                end
                [wasSuccess, response] = spy.upload(file, url, varargin{:});
            end

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=uploader);

            % No request starts a new upload; the first one fetches the URL of part 2
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
            testCase.Client.verifyRequestURL(1, '/data/big.bin/multipart/upload-1/2');
            testCase.Client.verifyRequestURL(2, '/data/big.bin/multipart/upload-1/3');
            testCase.verifyEqual(testCase.Client.getRequestPayload(3), ...
                '{"1":"first-etag","2":"etag1","3":"etag2"}');
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [1, 2]*testCase.PartSize);
            % The part of the manifest counts as done before the first request
            testCase.verifyEqual(completedBytesAtFirstCall, testCase.PartSize);
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileResumesAfterTheCurrentFolderChanged(testCase)
            % The manifest is found by the absolute path of the source
            % file, so a relative path from another folder still resumes.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            testCase.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(fileparts(sourceFile)));
            testCase.Client.reset();
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/2'));
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/3'));
            testCase.Client.addResponse('OK', struct());
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", "big.bin", ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            testCase.Client.verifyRequestURL(1, '/data/big.bin/multipart/upload-1/2');
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [1, 2]*testCase.PartSize);
        end

        function testUploadFileStartsOverWhenTheFileChangedButNotItsSize(testCase, timeShiftSeconds)
            % The parts sent before would join the rest of another
            % version of the file. A copy that keeps an older time, as
            % cp -p or a restored backup does, has changed as well.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            % One byte is overwritten in place, so the content changes and the size does not
            fileId = fopen(sourceFile, "r+");
            fwrite(fileId, uint8(1));
            fclose(fileId);
            shiftModificationTime(sourceFile, timeShiftSeconds);
            testCase.Client.reset();
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/data/big.bin/multipart');
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [0, 1, 2]*testCase.PartSize);
            testCase.verifyEqual(testCase.Client.getRequestPayload(5), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileDoesNotResumeTheUploadOfAnotherObject(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "other.bin");
            testCase.Client.reset();
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            % A new upload is started and every part is sent
            request = testCase.Client.getRequest(1);
            testCase.verifyTrue(endsWith(char(request.URL.EncodedURI), '/data/big.bin/multipart'));
            testCase.verifyNumElements(spy.Calls, 3);
            testCase.verifyEqual(testCase.Client.getRequestPayload(5), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            % The manifest of the other object stays for its own upload
            testCase.verifyNumElements(listFileNames(testCase.ResumeFolder), 1);
        end

        function testUploadFileDoesNotResumeTheUploadOfAnotherEnvironment(testCase)
            % An upload id is known only to the Data Proxy that gave it.
            testCase.applyFixture(ebrains.test.fixtures.PreferencesFixture());
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            upload = @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, ...
                Uploader=ebrains.mocks.SpyUploader().asFunction());
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            prodManifest = listFileNames(testCase.ResumeFolder);

            % In "int", a new upload is started and completed
            ebrains.useEnvironment("int")
            testCase.Client.reset();
            queueMultipartResponses(testCase.Client, 3, "int-upload");
            upload()

            request = testCase.Client.getRequest(1);
            testCase.verifyEqual(string(request.URL.EncodedURI), ...
                "https://data-proxy-int.ebrains.eu/api/v1/buckets/my-bucket/data/big.bin/multipart");
            testCase.Client.verifyRequestURL(2, '/data/big.bin/multipart/int-upload/1');
            testCase.verifyEqual(listFileNames(testCase.ResumeFolder), prodManifest);

            % Back in "prod", the first request is for part 2 of the interrupted upload
            ebrains.useEnvironment("prod")
            testCase.Client.reset();
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/2'));
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/3'));
            testCase.Client.addResponse('OK', struct());
            upload()

            testCase.Client.verifyRequestURL(1, ...
                'https://data-proxy.ebrains.eu/api/v1/buckets/my-bucket/data/big.bin/multipart/upload-1/2');
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileStartsOverWhenTheProxyNoLongerKnowsTheUpload(testCase)
            % A 404 from the part-URL request for the recorded upload id
            % is the one sign that the upload is gone from the Data Proxy.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            testCase.Client.reset();
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            queueMultipartResponses(testCase.Client, 3, "upload-2");
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            % The refused request for part 2 of the recorded upload, then
            % a new upload that sends every part
            testCase.verifyEqual(testCase.Client.getRequestCount(), 6);
            testCase.Client.verifyRequestURL(1, '/data/big.bin/multipart/upload-1/2');
            request = testCase.Client.getRequest(2);
            testCase.verifyTrue(endsWith(char(request.URL.EncodedURI), '/data/big.bin/multipart'));
            testCase.Client.verifyRequestURL(3, '/data/big.bin/multipart/upload-2/1');
            testCase.Client.verifyRequestURL(5, '/data/big.bin/multipart/upload-2/3');
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [0, 1, 2]*testCase.PartSize);
            testCase.verifyEqual(testCase.Client.getRequestPayload(6), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileStartsOverWhenTheResumedCompletionIsNotFound(testCase)
            % With every part recorded, the completion is the first
            % request of the resumed upload, and its 404 says the
            % upload is gone.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAtCompletion(testCase, sourceFile, "data/big.bin");
            testCase.Client.reset();
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            queueMultipartResponses(testCase.Client, 3, "upload-2");
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            testCase.verifyEqual(testCase.Client.getRequestCount(), 6);
            request = testCase.Client.getRequest(1);
            testCase.verifyTrue(endsWith(char(request.URL.EncodedURI), '/data/big.bin/multipart/upload-1'));
            request = testCase.Client.getRequest(2);
            testCase.verifyTrue(endsWith(char(request.URL.EncodedURI), '/data/big.bin/multipart'));
            testCase.verifyEqual(cellfun(@(c) c.Options.Offset, spy.Calls), [0, 1, 2]*testCase.PartSize);
            testCase.verifyEqual(testCase.Client.getRequestPayload(6), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileKeepsTheManifestWhenAResumedUploadFailsOtherwise(testCase)
            % Any refusal but a 404 may pass, so the recorded upload is
            % kept for the next call, and the error says how to start
            % over instead.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAfterFirstPart(testCase, sourceFile, "data/big.bin");
            manifestFile = fullfile(testCase.ResumeFolder, listFileNames(testCase.ResumeFolder));
            testCase.Client.reset();
            testCase.Client.addResponse('InternalServerError', struct('detail', 'Internal Server Error'));
            spy = ebrains.mocks.SpyUploader();

            exception = captureError(...
                @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                    DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction()));

            testCase.assertNotEmpty(exception, "Expected uploadFile to throw.");
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:getMultipartUploadUrl:InternalServerError');
            testCase.verifySubstring(exception.message, 'Internal Server Error');
            testCase.verifySubstring(exception.message, char(manifestFile));
            testCase.verifySubstring(exception.message, 'Resume=false');
            % No new upload is started, and the manifest still holds the
            % recorded upload
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.verifyEmpty(spy.Calls);
            manifest = jsondecode(fileread(manifestFile));
            testCase.verifyEqual(manifest.UploadId, 'upload-1');
            testCase.verifyEqual(string(manifest.PartETags), """first-etag""");
        end

        function testUploadFileKeepsTheManifestWhenTheCompletionTimesOut(testCase)
            % The proxy may have assembled the object although its gateway
            % answered 504. A repeated completion would then get the 404
            % queued here, which makes a resumed upload send every part again.
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            interruptUploadAtCompletion(testCase, sourceFile, "data/big.bin");
            manifestFile = fullfile(testCase.ResumeFolder, listFileNames(testCase.ResumeFolder));
            testCase.Client.reset();
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            spy = ebrains.mocks.SpyUploader();

            testCase.verifyError(@() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction()), ...
                'EBRAINS:Bucket:completeMultipartUpload:GatewayTimeout');

            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.verifyEmpty(spy.Calls);
            manifest = jsondecode(fileread(manifestFile));
            testCase.verifyEqual(manifest.UploadId, 'upload-1');
            testCase.verifyNumElements(manifest.PartETags, 3);
        end

        function testUploadFileFromAReadOnlyFolder(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            makeReadOnly(testCase, fileparts(sourceFile));
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction());

            testCase.verifyEqual(testCase.Client.getRequestPayload(5), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.verifyEqual(listFileNames(fileparts(sourceFile)), "big.bin");
        end

        function testUploadFileGoesOnWithoutResumeWhenTheManifestCannotBeWritten(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            mkdir(testCase.ResumeFolder)
            makeReadOnly(testCase, testCase.ResumeFolder);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();

            testCase.verifyWarning(...
                @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
                    DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction()), ...
                'EBRAINS:Bucket:CannotRecordUploadProgress');

            testCase.verifyEqual(testCase.Client.getRequestPayload(5), ...
                '{"1":"etag1","2":"etag2","3":"etag3"}');
            testCase.verifyEmpty(listFileNames(testCase.ResumeFolder));
        end

        function testUploadFileWritesNoManifestWithResumeFalse(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();
            refusal = {false, ebrains.mocks.SpyUploader.refused(503, 'SlowDown')};
            spy.Responses = {refusal, refusal, refusal};

            testCase.verifyError(...
                @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, Resume=false, DisplayMode="Command Window", ...
                    Client=testCase.Client, Uploader=spy.asFunction()), ...
                'EBRAINS:Bucket:UploadFailed');

            testCase.verifyFalse(isfolder(testCase.ResumeFolder));
            testCase.verifyEqual(listFileNames(fileparts(sourceFile)), "big.bin");
        end

        function testUploadFileMissingETagIsAnError(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            queueMultipartResponses(testCase.Client, 3);
            spy = ebrains.mocks.SpyUploader();
            spy.Responses = {{true, matlab.net.http.ResponseMessage(matlab.net.http.StatusCode.OK)}};

            testCase.verifyError(...
                @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                    Client=testCase.Client, Uploader=spy.asFunction()), ...
                'EBRAINS:Bucket:PartETagMissing');
        end

        function testUploadFilePartErrorHoldsNoSignedQuery(testCase)
            sourceFile = makeSourceFile(testCase, testCase.FileSize);
            testCase.Client.addResponse('OK', struct('uploadId', 'upload-1'));
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/part/1?X-Amz-Signature=SECRETSIG'));

            exception = captureError(...
                @() ebrains.bucket.uploadFile("my-bucket", "data/big.bin", sourceFile, ...
                    MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, DisplayMode="Command Window", ...
                    Client=testCase.Client, Uploader=@(source, url, varargin) failLikeHttpClient(url)));

            verifyNoSignedQuery(testCase, exception, "https://store.example.org/part/1")
            testCase.verifyEqual(exception.identifier, 'MATLAB:webservices:ConnectionRefused');
        end

        %% downloadFile
        function testDownloadFileMissingObjectIsReportedBeforeDownload(testCase)
            testCase.Client.addResponse('NotFound', 'Object not found');
            testCase.verifyError(...
                @() ebrains.bucket.downloadFile("my-bucket", "/file.txt", "target.txt", Client=testCase.Client), ...
                'EBRAINS:Bucket:getDownloadUrl:NotFound');
            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/file.txt');
        end

        function testDownloadFileRejectsFolderAsTarget(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.verifyError(...
                @() ebrains.bucket.downloadFile("my-bucket", "file.txt", folderFixture.Folder, Client=testCase.Client), ...
                'EBRAINS:Bucket:TargetIsFolder');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testDownloadFileFailedTransferLeavesTargetUntouched(testCase)
            % A refused connection fails the transfer of the default
            % downloader. The file at the target must be as it was, and the
            % downloader's temporary file must not remain next to it.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "existing.bin");
            writelines("previous content", targetFile);
            testCase.Client.addResponse('OK', struct('url', 'http://127.0.0.1:9/existing.bin'));

            testCase.verifyError(...
                @() ebrains.bucket.downloadFile("my-bucket", "existing.bin", targetFile, ...
                    Client=testCase.Client, DisplayMode="Command Window"), ...
                'MATLAB:webservices:ConnectionRefused');

            testCase.verifyEqual(strtrim(string(fileread(targetFile))), "previous content");
            testCase.verifyEqual(listFileNames(folderFixture.Folder), "existing.bin");
        end

        function testDownloadFileHandsTheTargetAndSignedUrlToTheDownloader(testCase)
            % The downloader writes the target itself, in a folder that is
            % created on demand.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "new folder", "file.txt");
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/file?sig=1'));
            downloads = {};
            downloader = @(target, url, varargin) recordDownload(target, url, varargin);
            function recordDownload(target, url, nameValues)
                downloads{end+1} = {target, url, nameValues};
                writelines("received", target);
            end

            ebrains.bucket.downloadFile("my-bucket", "sub/file.txt", targetFile, ...
                Client=testCase.Client, Downloader=downloader);

            testCase.assertNumElements(downloads, 1);
            testCase.verifyEqual(downloads{1}{1}, targetFile);
            testCase.verifyEqual(downloads{1}{2}, "https://store.example.org/file?sig=1");
            testCase.verifyEqual(downloads{1}{3}{2}, "sub/file.txt"); % Filename shown in the progress display
            testCase.verifyEqual(strtrim(string(fileread(targetFile))), "received");
        end

        function testDownloadFileHandsTheTemporarySuffixToTheDownloader(testCase)
            % The downloader receives the object in a temporary file next
            % to the target whose name ends in the suffix, ".part" unless
            % another is given.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "file.txt");
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/file?sig=1'));
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/file?sig=2'));
            suffixes = strings(1, 0);
            downloader = @(target, url, varargin) recordSuffix(target, varargin);
            function recordSuffix(target, nameValues)
                suffixes(end+1) = string(namedValue(nameValues, "TemporarySuffix"));
                writelines("received", target);
            end

            ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                Client=testCase.Client, Downloader=downloader);
            ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                Client=testCase.Client, Downloader=downloader, TemporarySuffix=".sync-part");

            testCase.verifyEqual(suffixes, [".part", ".sync-part"]);
        end

        function testDownloadFileHandsTheProgressFunctionsToTheDownloader(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "file.txt");
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/file?sig=1'));
            received = {};
            downloader = @(target, url, varargin) recordOptions(target, varargin);
            function recordOptions(target, nameValues)
                received = nameValues;
                writelines("received", target);
            end
            progressFcn = @(progress) disp(progress);
            cancelRequestedFcn = @() false;

            ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                Client=testCase.Client, Downloader=downloader, DisplayMode="None", ...
                ProgressFcn=progressFcn, CancelRequestedFcn=cancelRequestedFcn);

            testCase.verifyEqual(string(namedValue(received, "DisplayMode")), "None");
            testCase.verifyEqual(namedValue(received, "ProgressFcn"), progressFcn);
            testCase.verifyEqual(namedValue(received, "CancelRequestedFcn"), cancelRequestedFcn);
        end

        function testDownloadFileDownloaderErrorPropagates(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "file.txt");
            testCase.Client.addResponse('OK', struct('url', 'https://store.example.org/file?sig=1'));
            downloader = @(target, url, varargin) error('Test:TransferBroke', 'connection lost');

            testCase.verifyError(...
                @() ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                    Client=testCase.Client, Downloader=downloader), ...
                'Test:TransferBroke');
        end

        function testDownloadFileErrorHoldsNoSignedQuery(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "file.txt");
            signedUrl = "https://store.example.org/b/file.txt?X-Amz-Signature=SECRETSIG";
            testCase.Client.addResponse('OK', struct('url', signedUrl));

            exception = captureError(...
                @() ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                    Client=testCase.Client, Downloader=@(target, url, varargin) failLikeHttpClient(url)));

            verifyNoSignedQuery(testCase, exception, "https://store.example.org/b/file.txt")
            testCase.verifyEqual(exception.identifier, 'MATLAB:webservices:ConnectionRefused');
        end

        function testDownloadFileConnectionErrorHoldsNoSignedQuery(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            targetFile = fullfile(folderFixture.Folder, "file.txt");
            testCase.Client.addResponse('OK', struct('url', 'http://127.0.0.1:9/b/file.txt?X-Amz-Signature=SECRETSIG'));

            exception = captureError(...
                @() ebrains.bucket.downloadFile("my-bucket", "file.txt", targetFile, ...
                    Client=testCase.Client, DisplayMode="Command Window"));

            verifyNoSignedQuery(testCase, exception, "http://127.0.0.1:9/b/file.txt")
            testCase.verifyEqual(exception.identifier, 'MATLAB:webservices:ConnectionRefused');
        end

        %% createVirtualBucket
        function testCreateVirtualBucketCreatesEmptyFilesAndFolders(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            testCase.Client.addResponse('OK', makePage(["a.txt", "sub/b.txt", "emptydir/"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            aInfo = dir(fullfile(rootPath, "a.txt"));
            testCase.verifyEqual(aInfo.bytes, 0);
            bInfo = dir(fullfile(rootPath, "sub", "b.txt"));
            testCase.verifyEqual(bInfo.bytes, 0);
            testCase.verifyTrue(isfolder(fullfile(rootPath, "emptydir")));
        end

        function testCreateVirtualBucketCreatesNamesWithShellMetacharacters(testCase)
            % The empty files were once created with a shell "touch", which
            % left a literal "\ " in the name of every file with a space in
            % it. A "$" or a quote would break any return to shell quoting,
            % and none of these characters is reserved in a Windows file name.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            objectNames = [ ...
                "a file with spaces.txt", ...
                "cost $5.txt", ...
                "o'brien.txt", ...
                "nested folder/deeper $dir/it's here.txt"];
            testCase.Client.addResponse('OK', makePage(objectNames));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            for objectName = objectNames
                filePath = fullfile(rootPath, objectName);
                % Asserted, since the size check below cannot run without it
                testCase.assertTrue(isfile(filePath), ...
                    sprintf('No file was created at "%s".', filePath));
                fileInfo = dir(filePath);
                testCase.verifyEqual(fileInfo.bytes, 0);
            end
            testCase.verifyTrue(isfolder(fullfile(rootPath, "nested folder", "deeper $dir")));
        end

        function testCreateVirtualBucketKeepsExistingFiles(testCase)
            % Cloning again over a bucket whose files were downloaded must
            % not replace them with empty files.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            mkdir(rootPath)
            fileID = fopen(fullfile(rootPath, "a.txt"), "w");
            fprintf(fileID, "downloaded");
            fclose(fileID);
            testCase.Client.addResponse('OK', makePage(["a.txt", "b.txt"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            testCase.verifyEqual(fileread(fullfile(rootPath, "a.txt")), 'downloaded');
            testCase.verifyTrue(isfile(fullfile(rootPath, "b.txt")));
        end

        function testCreateVirtualBucketCreatesExtensionlessObjectsAsFiles(testCase)
            % The listing returns objects, not the folders implied by their
            % names, so a name without an extension is still a file.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            testCase.Client.addResponse('OK', makePage(["README", "sub/LICENSE"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            testCase.verifyTrue(isfile(fullfile(rootPath, "README")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "sub", "LICENSE")));
        end

        function testCreateVirtualBucketCreatesDirectoryMarkersAsFolders(testCase)
            % An object store marks the placeholder object of a folder with
            % a directory content type rather than a trailing "/". Here the
            % marker also arrives before the object below it, so the folder
            % has to be a folder for the file to be created at all.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            page = struct('objects', struct(...
                'name', {'markedFolder'; 'markedFolder/notes.txt'}, ...
                'bytes', {0; 0}, ...
                'content_type', {'application/directory'; 'text/plain'}));
            testCase.Client.addResponse('OK', page);
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            testCase.verifyTrue(isfolder(fullfile(rootPath, "markedFolder")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "markedFolder", "notes.txt")));
        end

        function testCreateVirtualBucketCreatesUntypedFolderMarkersAsFolders(testCase)
            % Buckets migrated from the old object storage mark a folder
            % with an empty object that has neither a trailing "/" nor a
            % directory content type. Only the objects below it show that
            % it is a folder.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            page = struct('objects', struct(...
                'name', {'Sbj001'; 'Sbj001/A160216'; 'Sbj001/A160216/trace.ibw'; 'notes'}, ...
                'bytes', {0; 0; 0; 0}, ...
                'content_type', {'binary/octet-stream'; 'binary/octet-stream'; 'binary/octet-stream'; 'binary/octet-stream'}));
            testCase.Client.addResponse('OK', page);
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client);

            testCase.verifyTrue(isfolder(fullfile(rootPath, "Sbj001")));
            testCase.verifyTrue(isfolder(fullfile(rootPath, "Sbj001", "A160216")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "Sbj001", "A160216", "trace.ibw")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "notes")), ...
                'An empty object with nothing below it stays a file.')
        end

        function testCreateVirtualBucketCreatesFolderOfPrefixAsRoot(testCase)
            % Paths are relative to the folder of the prefix, as for
            % ebrains.bucket.sync.fromBucket. The folder object of the
            % prefix itself is the root.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            testCase.Client.addResponse('OK', makePage(["set-a/", "set-a/x.txt", "set-a/sub/y.txt"]));
            testCase.Client.addResponse('OK', makePage(string.empty));

            ebrains.bucket.createVirtualBucket("my-bucket", rootPath, ...
                Prefix="set-a", Client=testCase.Client);

            testCase.Client.verifyRequestURL(2, 'prefix=set-a/&');
            testCase.verifyTrue(isfile(fullfile(rootPath, "x.txt")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "sub", "y.txt")));
            testCase.verifyFalse(isfolder(fullfile(rootPath, "set-a")));
        end

        function testCreateVirtualBucketReportsProgressWhenVerbose(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket"); %#ok<NASGU> read by evalc below
            testCase.Client.addResponse('OK', makePage("a.txt"));
            testCase.Client.addResponse('OK', makePage(string.empty));

            output = evalc(...
                'ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client, Verbose=true)');

            testCase.verifySubstring(output, 'Created 1/1 virtual files');
        end

        function testCreateVirtualBucketLeavesOutNamesThatEscapeTheRoot(testCase)
            % An object named with a ".." segment would be created outside
            % the root, so such names are left out with a warning. The
            % root sits in its own folder, so that a file created above it
            % would show up there.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            objectNames = ["../escape.txt", "sub/../../escape.sh", "a//b.txt", "ok.txt", "sub/ok.txt"];
            testCase.Client.addResponse('OK', makePage(objectNames));
            testCase.Client.addResponse('OK', makePage(string.empty));

            testCase.verifyWarning( ...
                @() ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client), ...
                'EBRAINS:Bucket:UnsafeObjectName');

            testCase.verifyTrue(isfile(fullfile(rootPath, "ok.txt")));
            testCase.verifyTrue(isfile(fullfile(rootPath, "sub", "ok.txt")));
            testCase.verifyEmpty(listFileNames(folderFixture.Folder), ...
                'Nothing may be created next to the root.');
            testCase.verifyFalse(isfile(fullfile(rootPath, "a", "b.txt")));
        end

        function testCreateVirtualBucketLeavesOutNamesWithAWindowsDrive(testCase)
            % A name whose first segment is a drive, "C:/x" or "c:x", is a
            % path on that drive on Windows, so it is left out like a name
            % with a ".." segment. On the other platforms fullfile keeps
            % the drive as a folder name, so a file created from such a
            % name would show up below the root.
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            objectNames = ["C:/drive.txt", "c:relative.txt", "ok.txt"];
            testCase.Client.addResponse('OK', makePage(objectNames));
            testCase.Client.addResponse('OK', makePage(string.empty));

            testCase.verifyWarning( ...
                @() ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client), ...
                'EBRAINS:Bucket:UnsafeObjectName');

            testCase.verifyEqual(listEntryNames(rootPath), [".ebrains", "ok.txt"]);
        end

        function testCreateVirtualBucketListErrorPropagates(testCase)
            folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rootPath = fullfile(folderFixture.Folder, "virtual-bucket");
            testCase.Client.addResponse('NotFound', 'Bucket not found');

            testCase.verifyError(...
                @() ebrains.bucket.createVirtualBucket("my-bucket", rootPath, Client=testCase.Client), ...
                'EBRAINS:Bucket:listObjects:NotFound');
        end
    end
end

function [recordProgress, getReports] = progressRecorder()
% progressRecorder - ProgressFcn that records each call, and a function that returns the record
%
%   The record is a containers.Map, a handle, so the two functions share it.
    record = containers.Map('KeyType', 'double', 'ValueType', 'any');
    recordProgress = @(nListed, nObjects) addReport(record, [nListed, nObjects]);
    getReports = @() reportsOf(record);
end

function addReport(record, report)
    record(record.Count + 1) = report; %#ok<NASGU> containers.Map is a handle
end

function reports = reportsOf(record)
    recorded = values(record);
    reports = vertcat(zeros(0, 2), recorded{:});
end

function bucketStat = makeStat(objectCount, bytes)
    bucketStat = struct('name', 'my-bucket', 'objects_count', objectCount, 'bytes', bytes);
end

function [limits, markers] = listingQueries(client)
% listingQueries - The limit and the marker ("" for none) of every request of a listing
    numRequests = client.getRequestCount();
    limits = zeros(1, numRequests);
    markers = strings(1, numRequests);
    for i = 1:numRequests
        query = client.getRequest(i).URL.Query;
        names = string({query.Name});
        limits(i) = double(string(query(names == "limit").Value));
        if any(names == "marker")
            markers(i) = string(query(names == "marker").Value);
        end
    end
end

function page = makePage(objectNames, byteSizes)
% makePage - Listing page as jsondecode returns it from the Data Proxy
%
%   One column struct per object, carrying the byte size the listing
%   reports. An empty JSON array decodes to [] rather than to an empty
%   struct, and the fixture keeps that shape so the code under test meets it.

    arguments
        objectNames string
        byteSizes double = zeros(size(objectNames))
    end

    if isempty(objectNames)
        page = struct('objects', []);
        return
    end
    names = cellstr(reshape(objectNames, [], 1));
    sizes = num2cell(reshape(byteSizes, [], 1));
    page = struct('objects', struct('name', names, 'bytes', sizes));
end

function sourceFile = makeSourceFile(testCase, numBytes)
% makeSourceFile - File of numBytes bytes in a temporary folder of the test
%
%   A file of more than a megabyte is created sparse through Java, since
%   the uploads of the tests never read it and the parts of a multipart
%   upload are at least 5 MiB; fseek of MATLAB cannot reach past the end
%   of a file.
    folderFixture = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
    sourceFile = fullfile(folderFixture.Folder, "big.bin");
    if numBytes > 2^20
        randomAccessFile = java.io.RandomAccessFile(char(sourceFile), "rw");
        randomAccessFile.setLength(numBytes);
        randomAccessFile.close();
    else
        fileId = fopen(sourceFile, "w");
        fwrite(fileId, uint8(1:numBytes));
        fclose(fileId);
    end
end

function queueMultipartResponses(client, numPartUrls, uploadId)
% queueMultipartResponses - Responses of a multipart upload the Data Proxy accepts
%
%   The upload id, one temporary URL per part request, and the completion.
    arguments
        client (1,1) ebrains.mocks.MockBucketsClient
        numPartUrls (1,1) double
        uploadId (1,1) string = "upload-1"
    end

    client.addResponse('OK', struct('uploadId', uploadId));
    for partRequest = 1:numPartUrls
        client.addResponse('OK', struct('url', "https://store.example.org/part/" + partRequest));
    end
    client.addResponse('OK', struct());
end

function interruptUploadAfterFirstPart(testCase, sourceFile, objectName)
% interruptUploadAfterFirstPart - Leave a manifest with one accepted part, as an interrupted upload does
%
%   The store accepts part 1 with the ETag "first-etag" and refuses part
%   2 three times, so the upload with id "upload-1" fails after part 1.
    queueMultipartResponses(testCase.Client, 4);
    spy = ebrains.mocks.SpyUploader();
    refusal = {false, ebrains.mocks.SpyUploader.refused(503, 'SlowDown')};
    spy.Responses = {{true, ebrains.mocks.SpyUploader.accepted("first-etag")}, refusal, refusal, refusal};

    testCase.assertError(@() ebrains.bucket.uploadFile("my-bucket", objectName, sourceFile, ...
        MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
        DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction()), ...
        'EBRAINS:Bucket:UploadFailed');
end

function interruptUploadAtCompletion(testCase, sourceFile, objectName)
% interruptUploadAtCompletion - Leave a manifest with every part accepted, as a failed completion does
%
%   The store accepts the three parts of the upload with id "upload-1"
%   and the Data Proxy refuses the completion with 500.
    testCase.Client.addResponse('OK', struct('uploadId', 'upload-1'));
    for partRequest = 1:3
        testCase.Client.addResponse('OK', struct('url', "https://store.example.org/part/" + partRequest));
    end
    testCase.Client.addResponse('InternalServerError', struct('detail', 'Internal Server Error'));
    spy = ebrains.mocks.SpyUploader();

    testCase.assertError(@() ebrains.bucket.uploadFile("my-bucket", objectName, sourceFile, ...
        MultipartThreshold=2^20, PartSize=testCase.PartSize, ResumeFolder=testCase.ResumeFolder, ...
        DisplayMode="Command Window", Client=testCase.Client, Uploader=spy.asFunction()), ...
        'EBRAINS:Bucket:completeMultipartUpload:InternalServerError');
end

function shiftModificationTime(filePath, offsetSeconds)
% shiftModificationTime - Move the modification time of a file by a number of seconds
    file = java.io.File(filePath);
    file.setLastModified(file.lastModified() + 1000*offsetSeconds);
end

function makeReadOnly(testCase, folder)
% makeReadOnly - Remove write access to a folder for the test, or skip the test where that has no effect
    fileattrib(folder, "-w");
    testCase.addTeardown(@() fileattrib(folder, "+w"));

    probeFile = fullfile(folder, "probe.txt");
    fileId = fopen(probeFile, "w");
    if fileId >= 0
        fclose(fileId);
        delete(probeFile)
        testCase.assumeFail("Files can still be created in a folder without write access on this system.")
    end
end

function fileNames = listFileNames(folder)
% listFileNames - Names of the files directly in a folder, as a string row
    listing = dir(folder);
    fileNames = string({listing(~[listing.isdir]).name});
end

function entryNames = listEntryNames(folder)
% listEntryNames - Names of the files and folders directly in a folder, as a string row
    listing = dir(folder);
    entryNames = setdiff(string({listing.name}), [".", ".."], "stable");
end

function [wasSuccess, response] = failLikeHttpClient(url) %#ok<STOUT> the outputs of an uploader
% failLikeHttpClient - Throw a connection error that names the URL, as the HTTP client does
    cause = MException('MATLAB:webservices:ConnectionRefused', ...
        'Error connecting to %s: Could not connect to server', url);
    exception = MException('MATLAB:webservices:ConnectionRefused', ...
        'Error connecting to %s: Could not connect to server', url);
    throw(exception.addCause(cause))
end

function value = namedValue(nameValues, name)
% namedValue - The value that follows name in a list of name-value arguments
    for i = 1:2:numel(nameValues)
        if string(nameValues{i}) == name
            value = nameValues{i + 1};
            return
        end
    end
    error('BucketFunctionsTest:NameNotGiven', 'No argument named "%s" was given.', name)
end

function exception = captureError(fcn)
% captureError - Return the error a function throws, or an empty MException if it throws none
    exception = MException.empty;
    try
        fcn();
    catch exception
    end
end

function verifyNoSignedQuery(testCase, exception, urlWithoutQuery)
% verifyNoSignedQuery - Verify that an error and its causes name the URL without its signature
    testCase.assertNotEmpty(exception, "Expected the transfer to throw.");
    messages = string(exception.message);
    for i = 1:numel(exception.cause)
        messages(end+1) = string(exception.cause{i}.message); %#ok<AGROW>
    end
    testCase.verifyNumElements(messages, 2);
    for message = messages
        testCase.verifySubstring(message, urlWithoutQuery);
        testCase.verifyFalse(contains(message, "SECRETSIG"), ...
            sprintf('The message "%s" holds the signature of the URL.', message));
    end
end
