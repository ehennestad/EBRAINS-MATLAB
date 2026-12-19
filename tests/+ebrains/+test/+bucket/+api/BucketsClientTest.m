classdef BucketsClientTest < matlab.unittest.TestCase
    % BucketsClientTest - Unit tests for ebrains.bucket.api.BucketsClient
    %
    % Uses MockBucketsClient so that no request reaches the Data Proxy.
    % The Environment preference selects the server of a request, so each
    % test runs with the default preferences.

    properties
        Client ebrains.mocks.MockBucketsClient
    end

    properties (TestParameter)
        % Names that the request path would resolve to another object or
        % bucket: the HTTP client drops "." and resolves ".." on the way
        dotSegmentName = struct( ...
            "ParentInMiddle", "a/../b.txt", ...
            "ParentFirst", "../other-bucket/x.txt", ...
            "ParentLast", "a/..", ...
            "CurrentFirst", "./b.txt", ...
            "CurrentInMiddle", "a/./b.txt")
        % Names whose dots are part of a segment rather than the whole of one
        dottedName = struct( ...
            "HiddenFile", ".hidden", ...
            "DoubleDotInName", "a..b/c.txt", ...
            "TrailingDots", "data../x.", ...
            "HiddenFolder", ".config/settings.json")
        objectMethod = struct( ...
            "getDownloadUrl", @(client, bucket, name) client.getDownloadUrl(bucket, name), ...
            "getUploadUrl", @(client, bucket, name) client.getUploadUrl(bucket, name), ...
            "renameObject", @(client, bucket, name) client.renameObject(bucket, name, "new.txt"), ...
            "copyObject", @(client, bucket, name) client.copyObject(bucket, name, "new.txt"), ...
            "deleteObject", @(client, bucket, name) client.deleteObject(bucket, name))
        % Each endpoint method called with a name that has a ".." segment
        endpointCallWithDotSegment = struct( ...
            "deleteBucket", @(client) client.deleteBucket(".."), ...
            "getBucketStat", @(client) client.getBucketStat(".."), ...
            "listObjects", @(client) client.listObjects(".."), ...
            "getDownloadUrl", @(client) client.getDownloadUrl("my-bucket", "a/../b.txt"), ...
            "getUploadUrl", @(client) client.getUploadUrl("my-bucket", "a/../b.txt"), ...
            "renameObject", @(client) client.renameObject("my-bucket", "a/../b.txt", "new.txt"), ...
            "copyObject", @(client) client.copyObject("my-bucket", "a/../b.txt", "new.txt"), ...
            "deleteObject", @(client) client.deleteObject("my-bucket", "a/../b.txt"))
        % Each endpoint method whose request is a PUT without a body
        endpointCallWithoutBody = struct( ...
            "getUploadUrl", @(client) client.getUploadUrl("my-bucket", "file.txt"), ...
            "initiateMultipartUpload", @(client) client.initiateMultipartUpload("my-bucket", "file.bin"), ...
            "getMultipartUploadUrl", @(client) client.getMultipartUploadUrl("my-bucket", "file.bin", "upload-1", 1), ...
            "copyObject", @(client) client.copyObject("my-bucket", "old.txt", "new.txt"))
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.applyFixture(ebrains.test.fixtures.PreferencesFixture());
            testCase.Client = ebrains.mocks.MockBucketsClient();
        end
    end

    methods (Test)
        %% createBucket
        function testCreateBucketPostsTheBucketName(testCase)
            % data-proxy-int.ebrains.eu answers 201 without a body for a new bucket.
            testCase.Client.addResponse('Created', '');

            testCase.Client.createBucket("my-collab");

            testCase.Client.verifyRequestMethod(1, 'POST');
            request = testCase.Client.getRequest(1);
            testCase.verifyEqual(string(request.URL.EncodedURI), ...
                "https://data-proxy.ebrains.eu/api/v1/buckets");
            payload = jsondecode(testCase.Client.getRequestPayload(1));
            testCase.verifyEqual(payload, struct('bucket_name', 'my-collab'));
        end

        function testCreateBucketReturnsTrueForANewBucket(testCase)
            testCase.Client.addResponse('Created', '');

            wasCreated = testCase.Client.createBucket("my-collab");

            testCase.verifyTrue(wasCreated);
        end

        function testCreateBucketReturnsFalseForAnExistingBucket(testCase)
            % data-proxy-int.ebrains.eu answers 204 without a body when the bucket exists.
            testCase.Client.addResponse('NoContent', '');

            wasCreated = testCase.verifyWarningFree(@() testCase.Client.createBucket("my-collab"));

            testCase.verifyFalse(wasCreated);
        end

        function testCreateBucketAcceptsTheDocumentedStatus(testCase)
            % The API spec documents 200 as the success status.
            testCase.Client.addResponse('OK', struct());

            wasCreated = testCase.Client.createBucket("my-collab");

            testCase.verifyTrue(wasCreated);
        end

        function testCreateBucketDisplaysNothingWithoutAnOutput(testCase)
            testCase.Client.addResponse('Created', '');
            client = testCase.Client; %#ok<NASGU>

            displayedText = evalc('client.createBucket("my-collab")');

            testCase.verifyEmpty(displayedText);
        end

        function testCreateBucketRejectsAnEmptyName(testCase)
            testCase.verifyError(@() testCase.Client.createBucket(""), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testCreateBucketForbidden(testCase)
            % data-proxy-int.ebrains.eu answers 403 when no collab or team
            % has the name, and when the account is not a member of the collab.
            testCase.Client.addResponse('Forbidden', struct('status_code', 403, ...
                'detail', 'You are not granted access to the requested resource.'));
            testCase.verifyError(@() testCase.Client.createBucket("no-such-collab"), ...
                'EBRAINS:Bucket:createBucket:Forbidden');
        end

        function testCreateBucketValidationError(testCase)
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'Validation error'));
            testCase.verifyError(@() testCase.Client.createBucket("my-collab"), ...
                'EBRAINS:Bucket:createBucket:UnprocessableEntity');
        end

        %% deleteBucket
        function testDeleteBucketSendsDeleteToTheBucketPath(testCase)
            testCase.Client.addResponse('OK', struct('failures', [], 'number_of_removals', 0));

            testCase.Client.deleteBucket("my-collab");

            testCase.Client.verifyRequestMethod(1, 'DELETE');
            request = testCase.Client.getRequest(1);
            testCase.verifyEqual(string(request.URL.EncodedURI), ...
                "https://data-proxy.ebrains.eu/api/v1/buckets/my-collab");
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testDeleteBucketReturnsAReplyWithoutFailures(testCase)
            % data-proxy-int.ebrains.eu answers with the fields failures,
            % an empty list, and number_of_removals.
            reply = struct('failures', [], 'number_of_removals', 3);
            testCase.Client.addResponse('OK', reply);

            deleteResult = testCase.Client.deleteBucket("my-collab");

            testCase.verifyEqual(deleteResult, reply);
        end

        function testDeleteBucketDisplaysNothingWithoutAnOutput(testCase)
            testCase.Client.addResponse('OK', struct('failures', [], 'number_of_removals', 0));
            client = testCase.Client; %#ok<NASGU>

            displayedText = evalc('client.deleteBucket("my-collab")');

            testCase.verifyEmpty(displayedText);
        end

        function testDeleteBucketRejectsAnEmptyName(testCase)
            testCase.verifyError(@() testCase.Client.deleteBucket(""), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testDeleteBucketRaisesTheFailuresOfTheReply(testCase)
            % The API spec describes failures as a list of texts.
            reply = jsondecode('{"failures": ["a.txt: 100% refused", "b.txt"], "number_of_removals": 1}');
            testCase.Client.addResponse('OK', reply);

            try
                testCase.Client.deleteBucket("my-collab");
                testCase.verifyFail('A reply with failures must raise an error.')
            catch exception
                testCase.verifyEqual(exception.identifier, 'EBRAINS:Bucket:BucketDeletionFailures');
                testCase.verifySubstring(exception.message, 'a.txt: 100% refused; b.txt');
            end
        end

        function testDeleteBucketRefusesANameWithASlash(testCase)
            testCase.verifyError(@() testCase.Client.deleteBucket("my-collab/data/"), ...
                'EBRAINS:Bucket:SlashInBucketName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testDeleteBucketValidationError(testCase)
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'Validation error'));
            testCase.verifyError(@() testCase.Client.deleteBucket("my-collab"), ...
                'EBRAINS:Bucket:deleteBucket:UnprocessableEntity');
        end

        %% getBucketStat
        function testGetBucketStatSuccess(testCase)
            bucketStat = struct('name', 'my-bucket', 'objects_count', 3, 'bytes', 1024);
            testCase.Client.addResponse('OK', bucketStat);

            result = testCase.Client.getBucketStat("my-bucket");

            testCase.verifyEqual(result, bucketStat);
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, ...
                'https://data-proxy.ebrains.eu/api/v1/buckets/my-bucket/stat');
        end

        function testGetBucketStatInIntEnvironment(testCase)
            ebrains.useEnvironment("int")
            testCase.Client.addResponse('OK', struct('name', 'my-bucket'));

            testCase.Client.getBucketStat("my-bucket");

            testCase.Client.verifyRequestURL(1, ...
                'https://data-proxy-int.ebrains.eu/api/v1/buckets/my-bucket/stat');
        end

        function testGetBucketStatNotFound(testCase)
            testCase.Client.addResponse('NotFound', struct('detail', 'Bucket not found'));
            testCase.verifyError(@() testCase.Client.getBucketStat("my-bucket"), ...
                'EBRAINS:Bucket:getBucketStat:NotFound');
        end

        %% listObjects
        function testListObjectsSuccess(testCase)
            page = struct('objects', struct('name', {'a.txt'; 'b.txt'}));
            testCase.Client.addResponse('OK', page);

            result = testCase.Client.listObjects("my-bucket");

            testCase.verifyEqual(result, page);
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, 'https://data-proxy.ebrains.eu/api/v1/buckets/my-bucket');
        end

        function testListObjectsPassesQueryParameters(testCase)
            testCase.Client.addResponse('OK', struct('objects', []));

            testCase.Client.listObjects("my-bucket", limit=100, marker="last.txt", prefix="sub");

            testCase.Client.verifyRequestURL(1, 'limit=100');
            testCase.Client.verifyRequestURL(1, 'marker=last.txt');
            testCase.Client.verifyRequestURL(1, 'prefix=sub');
        end

        function testListObjectsServerError(testCase)
            testCase.Client.addResponse('InternalServerError', []);
            testCase.verifyError(@() testCase.Client.listObjects("my-bucket"), ...
                'EBRAINS:Bucket:listObjects:InternalServerError');
        end

        %% getDownloadUrl
        function testGetDownloadUrlReturnsTemporaryUrl(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://swift.example.org/tmp?sig=1'));

            downloadUrl = testCase.Client.getDownloadUrl("my-bucket", "file.txt");

            testCase.verifyEqual(downloadUrl, "https://swift.example.org/tmp?sig=1");
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/file.txt?redirect=0');
        end

        function testGetDownloadUrlSendsFoldersAsPathSegments(testCase)
            % Folders in the name are path separators to the Data Proxy.
            % Sent as %2F, the temporary URL it signs is refused by the
            % object store.
            testCase.Client.addResponse('OK', struct('url', 'https://swift.example.org/tmp'));

            testCase.Client.getDownloadUrl("my-bucket", "sub dir/file name.txt");

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/sub%20dir/file%20name.txt');
        end

        function testGetDownloadUrlEncodesRawCharactersInReturnedUrl(testCase)
            % The Data Proxy hands out temporary URLs with raw spaces in the
            % object path and in the content-disposition value.
            testCase.Client.addResponse('OK', struct('url', ...
                'https://rgw.example.org/b/blå fil.png?response-content-disposition=attachment; filename=blå fil.png&X-Amz-Signature=1'));

            downloadUrl = testCase.Client.getDownloadUrl("my-bucket", "blå fil.png");

            testCase.verifyEqual(downloadUrl, ...
                "https://rgw.example.org/b/bl%C3%A5%20fil.png?response-content-disposition=attachment;%20filename=bl%C3%A5%20fil.png&X-Amz-Signature=1");
        end

        function testGetDownloadUrlLeavesEncodedUrlUnchanged(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://rgw.example.org/b/a%20file.png?x=%2F&y=1'));

            downloadUrl = testCase.Client.getDownloadUrl("my-bucket", "a file.png");

            testCase.verifyEqual(downloadUrl, "https://rgw.example.org/b/a%20file.png?x=%2F&y=1");
        end

        function testGetDownloadUrlPassesOptionalParameters(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://swift.example.org/tmp'));

            testCase.Client.getDownloadUrl("my-bucket", "file.txt", inline=true, ttl=60);

            testCase.Client.verifyRequestURL(1, 'inline=1');
            testCase.Client.verifyRequestURL(1, 'ttl=60');
        end

        function testGetDownloadUrlNotFound(testCase)
            testCase.Client.addResponse('NotFound', 'Object not found');
            testCase.verifyError(@() testCase.Client.getDownloadUrl("my-bucket", "file.txt"), ...
                'EBRAINS:Bucket:getDownloadUrl:NotFound');
        end

        %% getUploadUrl
        function testGetUploadUrlReturnsTemporaryUrl(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://swift.example.org/up?sig=1'));

            uploadUrl = testCase.Client.getUploadUrl("my-bucket", "sub dir/file.txt");

            testCase.verifyEqual(uploadUrl, "https://swift.example.org/up?sig=1");
            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/sub%20dir/file.txt');
        end

        function testGetUploadUrlSendsNoBodyAndNoQuery(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://swift.example.org/up'));

            testCase.Client.getUploadUrl("my-bucket", "file.txt");

            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
            testCase.verifyFalse(contains(char(request.URL.EncodedURI), '?'));
        end

        function testGetUploadUrlValidationError(testCase)
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'invalid name'));
            testCase.verifyError(@() testCase.Client.getUploadUrl("my-bucket", "file.txt"), ...
                'EBRAINS:Bucket:getUploadUrl:UnprocessableEntity');
        end

        %% initiateMultipartUpload
        function testInitiateMultipartUploadReturnsUploadId(testCase)
            testCase.Client.addResponse('OK', struct('uploadId', 'upload-1'));

            uploadId = testCase.Client.initiateMultipartUpload("my-bucket", "sub dir/file.bin");

            testCase.verifyEqual(uploadId, "upload-1");
            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/sub%20dir/file.bin/multipart');
            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testInitiateMultipartUploadForbidden(testCase)
            testCase.Client.addResponse('Forbidden', struct('detail', 'Not authenticated'));
            testCase.verifyError(@() testCase.Client.initiateMultipartUpload("my-bucket", "file.bin"), ...
                'EBRAINS:Bucket:initiateMultipartUpload:Forbidden');
        end

        %% getMultipartUploadUrl
        function testGetMultipartUploadUrlReturnsTemporaryUrl(testCase)
            testCase.Client.addResponse('OK', struct('url', ...
                'https://rgw.example.org/b/file.bin?partNumber=2&uploadId=upload-1&X-Amz-Signature=1'));

            partUrl = testCase.Client.getMultipartUploadUrl("my-bucket", "sub dir/file.bin", "upload-1", 2);

            testCase.verifyEqual(partUrl, ...
                "https://rgw.example.org/b/file.bin?partNumber=2&uploadId=upload-1&X-Amz-Signature=1");
            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, ...
                '/api/v1/buckets/my-bucket/sub%20dir/file.bin/multipart/upload-1/2');
            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testGetMultipartUploadUrlEncodesRawCharactersInReturnedUrl(testCase)
            testCase.Client.addResponse('OK', struct('url', 'https://rgw.example.org/b/blå fil.bin?uploadId=1'));

            partUrl = testCase.Client.getMultipartUploadUrl("my-bucket", "blå fil.bin", "1", 1);

            testCase.verifyEqual(partUrl, "https://rgw.example.org/b/bl%C3%A5%20fil.bin?uploadId=1");
        end

        function testGetMultipartUploadUrlNotFound(testCase)
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            testCase.verifyError(...
                @() testCase.Client.getMultipartUploadUrl("my-bucket", "file.bin", "upload-1", 1), ...
                'EBRAINS:Bucket:getMultipartUploadUrl:NotFound');
        end

        %% completeMultipartUpload
        function testCompleteMultipartUploadSendsETagMapWithoutQuotes(testCase)
            % The store returns each ETag in double quotes; the Data Proxy
            % takes the map without them.
            testCase.Client.addResponse('OK', struct());

            testCase.Client.completeMultipartUpload("my-bucket", "sub dir/file.bin", "upload-1", ...
                ["""etag-a""", "etag-b"]);

            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/sub%20dir/file.bin/multipart/upload-1');
            testCase.verifyEqual(testCase.Client.getRequestPayload(1), '{"1":"etag-a","2":"etag-b"}');
        end

        function testCompleteMultipartUploadKeysEveryPartByItsNumber(testCase)
            % With ten parts or more the keys no longer sort as numbers,
            % which does not matter to a JSON object.
            testCase.Client.addResponse('OK', struct());
            etags = "etag" + string(1:12);

            testCase.Client.completeMultipartUpload("my-bucket", "file.bin", "upload-1", etags);

            % jsondecode prefixes a numeric key with "x" to make a field name
            etagMap = jsondecode(testCase.Client.getRequestPayload(1));
            testCase.verifyNumElements(fieldnames(etagMap), 12);
            testCase.verifyEqual(etagMap.x1, 'etag1');
            testCase.verifyEqual(etagMap.x12, 'etag12');
        end

        function testCompleteMultipartUploadServerError(testCase)
            testCase.Client.addResponse('InternalServerError', struct('detail', 'Internal Server Error'));
            testCase.verifyError(...
                @() testCase.Client.completeMultipartUpload("my-bucket", "file.bin", "upload-1", "etag"), ...
                'EBRAINS:Bucket:completeMultipartUpload:InternalServerError');
        end

        %% renameObject
        function testRenameObjectKeepsTrailingSlashOfFolderName(testCase)
            testCase.Client.addResponse('OK', struct());

            testCase.Client.renameObject("my-bucket", "old folder/", "new folder/");

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/old%20folder/');
        end

        function testRenameObjectSendsPatchWithPayload(testCase)
            testCase.Client.addResponse('OK', struct());

            testCase.Client.renameObject("my-bucket", "old.txt", "new.txt");

            testCase.Client.verifyRequestMethod(1, 'PATCH');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/old.txt?');
            testCase.verifyEqual(testCase.Client.getRequestPayload(1), ...
                '{"rename":{"target_name":"new.txt"}}');
        end

        function testRenameObjectTurnsOffTheSuccessMailUnlessAsked(testCase)
            % The proxy mails the account for every finished rename unless
            % the request says otherwise.
            testCase.Client.addResponse('OK', struct());
            testCase.Client.addResponse('OK', struct());

            testCase.Client.renameObject("my-bucket", "old.txt", "new.txt");
            testCase.Client.renameObject("my-bucket", "old.txt", "new.txt", SendSuccessEmail=true);

            testCase.Client.verifyRequestURL(1, 'send_success_email=0');
            testCase.Client.verifyRequestURL(2, 'send_success_email=1');
        end

        function testRenameObjectAcceptsQueuedRename(testCase)
            % 201 means the proxy has queued the rename; it is accepted as
            % 200 is.
            testCase.Client.addResponse('Created', struct('status_code', 201, ...
                'detail', 'Your rename is processing.'));

            testCase.Client.renameObject("my-bucket", "old.txt", "new.txt");

            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testRenameObjectValidationError(testCase)
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'invalid name'));
            testCase.verifyError(@() testCase.Client.renameObject("my-bucket", "old.txt", "new.txt"), ...
                'EBRAINS:Bucket:renameObject:UnprocessableEntity');
        end

        %% copyObject
        function testCopyObjectSendsPutWithTargetInQueryAndNoBody(testCase)
            testCase.Client.addResponse('OK', struct());

            testCase.Client.copyObject("my-bucket", "sub dir/old.txt", "new dir/new.txt");

            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/sub%20dir%2Fold.txt/copy?');
            testCase.Client.verifyRequestURL(1, 'name=new+dir/new.txt');
            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testCopyObjectSendsFolderNameAsOneSegment(testCase)
            % The trailing "/" of a folder name must reach the proxy as part
            % of the name; as a path separator before "copy" it would be
            % collapsed away and the request would copy a single object.
            testCase.Client.addResponse('OK', struct());

            testCase.Client.copyObject("my-bucket", "old folder/", "new folder/");

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/old%20folder%2F/copy?');
            testCase.Client.verifyRequestURL(1, 'name=new+folder/');
        end

        function testCopyObjectTurnsOffTheSuccessMailUnlessAsked(testCase)
            % The proxy mails the account for every finished copy unless
            % the request says otherwise.
            testCase.Client.addResponse('OK', struct());
            testCase.Client.addResponse('OK', struct());

            testCase.Client.copyObject("my-bucket", "old.txt", "new.txt");
            testCase.Client.copyObject("my-bucket", "old.txt", "new.txt", SendSuccessEmail=true);

            testCase.Client.verifyRequestURL(1, 'send_success_email=0');
            testCase.Client.verifyRequestURL(2, 'send_success_email=1');
        end

        function testCopyObjectAcceptsQueuedCopy(testCase)
            % 201 means the proxy has queued the copy; it is accepted as
            % 200 is.
            testCase.Client.addResponse('Created', struct('status_code', 201, ...
                'detail', 'Your copy is processing.'));

            testCase.Client.copyObject("my-bucket", "old.txt", "new.txt");

            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testCopyObjectEncodesTheTargetInTheQuery(testCase)
            % A "+" or "&" in a target name must not reach the proxy as a
            % space or as a parameter separator.
            testCase.Client.addResponse('OK', struct());

            testCase.Client.copyObject("my-bucket", "old.txt", "a+b&c d.txt");

            testCase.Client.verifyRequestURL(1, 'name=a%2Bb%26c+d.txt');
        end

        function testCopyObjectValidationError(testCase)
            testCase.Client.addResponse('UnprocessableEntity', struct('detail', 'invalid name'));
            testCase.verifyError(@() testCase.Client.copyObject("my-bucket", "old.txt", "new.txt"), ...
                'EBRAINS:Bucket:copyObject:UnprocessableEntity');
        end

        %% deleteObject
        function testDeleteObjectSendsDeleteWithoutBody(testCase)
            testCase.Client.addResponse('OK', struct());

            testCase.Client.deleteObject("my-bucket", "sub dir/old.txt");

            testCase.Client.verifyRequestMethod(1, 'DELETE');
            testCase.Client.verifyRequestURL(1, '/api/v1/buckets/my-bucket/sub%20dir/old.txt');
            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testDeleteObjectAcceptsQueuedFolderDeletion(testCase)
            % The proxy queues a folder deletion and answers 201 rather
            % than 200; that is success, not an error.
            testCase.Client.addResponse('Created', struct('status_code', 201, ...
                'detail', 'Your deletion request is getting processed.'));

            testCase.Client.deleteObject("my-bucket", "old folder/");

            testCase.Client.verifyRequestURL(1, '/buckets/my-bucket/old%20folder/');
        end

        function testDeleteObjectNotFound(testCase)
            testCase.Client.addResponse('NotFound', struct('detail', 'Object not found'));
            testCase.verifyError(@() testCase.Client.deleteObject("my-bucket", "old.txt"), ...
                'EBRAINS:Bucket:deleteObject:NotFound');
        end

        %% Names with "." or ".." segments
        function testObjectNameWithDotSegmentIsRefusedBeforeARequest(testCase, objectMethod, dotSegmentName)
            testCase.verifyError(@() objectMethod(testCase.Client, "my-bucket", dotSegmentName), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testBucketNameThatIsADotSegmentIsRefused(testCase, objectMethod)
            testCase.verifyError(@() objectMethod(testCase.Client, "..", "x.txt"), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyError(@() testCase.Client.getBucketStat("."), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testRenameTargetWithDotSegmentIsRefused(testCase, dotSegmentName)
            testCase.verifyError( ...
                @() testCase.Client.renameObject("my-bucket", "old.txt", dotSegmentName), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testCopyTargetWithDotSegmentIsRefused(testCase, dotSegmentName)
            testCase.verifyError( ...
                @() testCase.Client.copyObject("my-bucket", "old.txt", dotSegmentName), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testNameWithDotSegmentIsRefusedBeforeTheTokenLookup(testCase, endpointCallWithDotSegment)
            % The real client asks the token client for the request header,
            % which can refresh a token or start a login, so a name that is
            % refused anyway is refused before the header is built.
            testCase.verifyError(@() endpointCallWithDotSegment(testCase.Client), ...
                'EBRAINS:Bucket:DotSegmentInName');
            testCase.verifyEqual(testCase.Client.DefaultHeaderCallCount, 0);
        end

        function testObjectNameWithDotsWithinSegmentsIsSent(testCase, dottedName)
            testCase.Client.addResponse('OK', struct());

            testCase.Client.deleteObject("my-bucket", dottedName);

            request = testCase.Client.getRequest(1);
            testCase.verifyTrue(endsWith(strjoin(request.URL.Path, "/"), "/my-bucket/" + dottedName));
        end 
        
        %% Requests without a body
        function testRequestWithoutBodyIsSentWithTheBodyWarningOff(testCase, endpointCallWithoutBody)
            % MATLAB warns when a PUT without a body is sent, which is the
            % request these endpoints take.
            testCase.applyFixture(ebrains.test.fixtures.EnabledWarningFixture('MATLAB:http:BodyExpectedFor'));
            testCase.Client.addResponse('OK', ...
                struct('url', 'https://swift.example.org/up', 'uploadId', 'upload-1'));

            endpointCallWithoutBody(testCase.Client);

            testCase.verifyEqual(testCase.Client.getRequest(1).BodyWarningState, "off");
        end

        %% Timeouts
        function testRequestsFailWhenNoDataArrivesForTheTimeout(testCase)
            % Without a DataTimeout, a request to a server that has stopped
            % answering waits forever.
            testCase.Client.addResponse('OK', struct('objects_count', 3, 'bytes', 1024));
            testCase.Client.addResponse('OK', struct());

            testCase.Client.getBucketStat("my-bucket");
            testCase.Client.deleteObject("my-bucket", "old.txt");

            expectedTimeout = ebrains.bucket.api.BucketsClient.DATA_TIMEOUT_SECONDS;
            testCase.verifyLessThan(expectedTimeout, Inf);
            for index = 1:2
                options = testCase.Client.getRequest(index).Options;
                testCase.verifyEqual(options.DataTimeout, expectedTimeout);
            end
        end
    end
end
