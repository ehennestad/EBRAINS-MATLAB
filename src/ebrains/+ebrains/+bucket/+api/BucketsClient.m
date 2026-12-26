classdef BucketsClient < ebrains.common.internal.HttpClient
% BucketsClient - Client for the bucket endpoints of the EBRAINS Data Proxy
%
%   Each method mirrors one endpoint under /buckets of the Data Proxy API:
%   creating and deleting a bucket, bucket stat, one page of the object
%   listing, temporary download and upload URLs, the three requests of a
%   multipart upload, and rename, copy and delete of an object.
%   An object name that holds "/" (a folder within the bucket) is sent with
%   the "/" as path separators, since the proxy takes the rest of the path
%   as the name. The copy endpoint is the exception: copyObject sends the
%   name as one segment with every "/" encoded, which its folder form
%   needs. The temporary URLs the proxy returns are made valid URLs before
%   they are handed back; see the local functions in this file.
%
%   The requests go to the Data Proxy of the Environment preference:
%   data-proxy.ebrains.eu for "prod" (the default) and
%   data-proxy-int.ebrains.eu for "int". ebrains.useEnvironment sets the
%   preference for the current MATLAB session.
%
%   The functions of the ebrains.bucket namespace build on this client and
%   are the intended entry point. Use the client directly when an endpoint
%   is needed on its own.
%
%   A request that only reads is sent again after a 429, 502, 503 or 504
%   response or a timeout, and a PUT or DELETE request after a 429 or 503,
%   at most MaxRetries times (default 3; 0 turns retries off) and at most
%   once after a 504 or a timeout. The first retry waits RetryDelay seconds
%   (default 1), and each further one twice as long as the one before.
%
%   Example:
%       client = ebrains.bucket.api.BucketsClient();
%       bucketStat = client.getBucketStat("my-bucket");
%
%   See also ebrains.bucket.listBucketObjects, ebrains.bucket.getBucketObject,
%   ebrains.bucket.renameObject, ebrains.bucket.copyObject, ebrains.bucket.deleteObject

    properties (Constant, Access = protected)
        ErrorIdPrefix = "EBRAINS:Bucket"
    end

    properties (Constant, Hidden)
        % Seconds a request may go without receiving data before it fails.
        % DataTimeout limits both the wait for the response header and a
        % pause within the response body, whereas the HTTPOptions default
        % of Inf waits forever for a server that has stopped answering.
        DATA_TIMEOUT_SECONDS = 120
    end

    methods
        function wasCreated = createBucket(obj, bucketName)
        % createBucket - Create a bucket
        %
        %   client.createBucket(bucketName) creates the bucket with the
        %   given name. A collab has no bucket until one is created for
        %   it, and the bucket of a collab has the name of the collab. A
        %   bucket that exists already is left as it is.
        %
        %   wasCreated = client.createBucket(bucketName) also returns
        %   whether the request created the bucket: true when it did, and
        %   false when the bucket existed already.
        %
        %   The Data Proxy answers 201 (Created) for a new bucket and 204
        %   (No Content) for one that exists. It answers 403 (Forbidden)
        %   when no collab or team has the name, and when the account
        %   sending the request is not a member of the collab. These
        %   answers were seen on the integration server,
        %   data-proxy-int.ebrains.eu, and the production server is
        %   expected to give the same. The API spec documents 200 (OK) as
        %   the only success status.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
            end

            payload = struct('bucket_name', bucketName);

            apiUri = obj.buildApiUri("buckets");
            request = obj.initializeRequestMessage("POST", JSONPayload=jsonencode(payload));
            response = obj.sendRequest(request, apiUri);

            % data-proxy-int.ebrains.eu answers 201 (Created) when it has
            % created the bucket and 204 (No Content) when the bucket
            % exists already. The API spec documents 200 (OK) as the only
            % success status, so that status is accepted too.
            successStatusCodes = [ ...
                matlab.net.http.StatusCode.Created, ...
                matlab.net.http.StatusCode.NoContent, ...
                matlab.net.http.StatusCode.OK];
            if ~ismember(response.StatusCode, successStatusCodes)
                obj.throwError("createBucket", response)
            end

            % Returned only when asked for, so that a call without a
            % semicolon does not display the value. The spec does not say
            % whether a 200 (OK) means that the bucket was created; it is
            % taken as created.
            if nargout > 0
                wasCreated = response.StatusCode ~= matlab.net.http.StatusCode.NoContent;
            end
        end

        function deleteResult = deleteBucket(obj, bucketName)
        % deleteBucket - Delete a bucket
        %
        %   client.deleteBucket(bucketName) deletes the bucket with the
        %   given name. The toolbox asks for no confirmation and cannot
        %   restore a bucket. The integration server,
        %   data-proxy-int.ebrains.eu, deletes an empty bucket; the effect
        %   on a bucket that holds objects has not been observed. The
        %   request goes to the Data Proxy only, so the collab of the
        %   bucket is not part of it.
        %
        %   A name that contains "/" raises
        %   EBRAINS:Bucket:SlashInBucketName before a request is sent. Use
        %   deleteObject to delete an object or a folder of a bucket.
        %
        %   deleteResult = client.deleteBucket(bucketName) also returns
        %   the reply of the endpoint, a struct with the field failures, a
        %   list of texts, and the field number_of_removals, a count that
        %   can be empty according to the API spec. A reply whose failures
        %   are not empty raises EBRAINS:Bucket:BucketDeletionFailures
        %   with the texts.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
            end

            % DELETE /buckets/<bucket>/<name> is the request that deletes
            % an object or a folder, so a "/" names one of these and not a
            % bucket.
            if contains(bucketName, "/")
                error('EBRAINS:Bucket:SlashInBucketName', ...
                    ['The bucket name "%s" contains "/". Give the name of the bucket alone, or use ' ...
                     'deleteObject to delete an object or a folder of a bucket.'], bucketName)
            end

            apiUri = obj.buildApiUri(["buckets", bucketName]);
            request = obj.initializeRequestMessage("DELETE");
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode ~= "OK"
                obj.throwError("deleteBucket", response)
            end

            failures = string(response.Body.Data.failures);
            if ~isempty(failures)
                error('EBRAINS:Bucket:BucketDeletionFailures', ...
                    'The Data Proxy reported failures of the deletion of bucket "%s": %s', ...
                    bucketName, join(failures, "; "))
            end

            % Returned only when asked for, so that a call without a
            % semicolon does not display the value.
            if nargout > 0
                deleteResult = response.Body.Data;
            end
        end

        function bucketStat = getBucketStat(obj, bucketName)
        % getBucketStat - Get the stat record of a bucket
        %
        %   bucketStat = client.getBucketStat(bucketName) returns a struct
        %   with the fields name, objects_count, bytes and last_modified as
        %   reported by the stat endpoint. The endpoint answers in a single
        %   request, so use it for counts and sizes rather than listing
        %   every object of the bucket.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
            end

            apiUri = obj.buildApiUri(["buckets", bucketName, "stat"]);
            request = obj.initializeRequestMessage("GET");
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode == "OK"
                bucketStat = response.Body.Data;
            else
                obj.throwError("getBucketStat", response)
            end
        end

        function page = listObjects(obj, bucketName, optionalParams, options)
        % listObjects - List one page of the objects of a bucket
        %
        %   page = client.listObjects(bucketName) returns the first page of
        %   objects as a struct whose field objects is a struct array with
        %   one element per object.
        %
        %   page = client.listObjects(bucketName, Name=Value) passes the
        %   query parameters of the endpoint:
        %       prefix    - Only objects whose name starts with this text
        %       delimiter - Character that separates folder levels in names
        %       marker    - Name of the object after which the page starts
        %       limit     - Maximum number of objects on the page
        %
        %   page = client.listObjects(..., RetryAfterTimeout=false) does not
        %   send the request again after a 504 (Gateway Timeout) response or
        %   a timeout. Pass it to ask for a smaller page instead, since the
        %   time of a request grows with the objects on the page. The
        %   default is true.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                optionalParams.prefix (1,1) string
                optionalParams.delimiter (1,1) string
                optionalParams.marker (1,1) string
                optionalParams.limit (1,1) int32
                options.RetryAfterTimeout (1,1) logical = true
            end

            apiUri = obj.buildApiUri(["buckets", bucketName], struct.empty, optionalParams);
            request = obj.initializeRequestMessage("GET");
            response = obj.sendRequest(request, apiUri, RetryAfterTimeout=options.RetryAfterTimeout);

            if response.StatusCode == "OK"
                page = response.Body.Data;
            else
                obj.throwError("listObjects", response)
            end
        end

        function downloadUrl = getDownloadUrl(obj, bucketName, objectName, optionalParams)
        % getDownloadUrl - Get a temporary URL from which an object can be downloaded
        %
        %   downloadUrl = client.getDownloadUrl(bucketName, objectName)
        %   returns the URL as a string.
        %
        %   downloadUrl = client.getDownloadUrl(..., Name=Value) passes the
        %   query parameters of the endpoint:
        %       inline - Logical, passed through to the endpoint
        %       ttl    - Time to live of the URL, passed through to the endpoint

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
                optionalParams.inline (1,1) logical
                optionalParams.ttl (1,1) int32
            end

            % Without redirect=false the endpoint redirects to the object
            % itself instead of answering with the temporary URL.
            requiredParams = struct('redirect', false);

            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName)], ...
                requiredParams, optionalParams);
            request = obj.initializeRequestMessage("GET");
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode == "OK"
                downloadUrl = encodeRawUrlCharacters(response.Body.Data.url);
            else
                obj.throwError("getDownloadUrl", response)
            end
        end

        function uploadUrl = getUploadUrl(obj, bucketName, objectName)
        % getUploadUrl - Get a temporary URL to which an object can be uploaded
        %
        %   uploadUrl = client.getUploadUrl(bucketName, objectName) returns
        %   the URL as a string. A PUT of the file content to that URL
        %   creates or replaces the object, which
        %   ebrains.external.webprogress.upload does with a progress
        %   display.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
            end

            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName)]);
            request = obj.initializeRequestMessage("PUT");
            response = obj.sendRequestWithoutBody(request, apiUri);

            if response.StatusCode == "OK"
                uploadUrl = encodeRawUrlCharacters(response.Body.Data.url);
            else
                obj.throwError("getUploadUrl", response)
            end
        end

        function uploadId = initiateMultipartUpload(obj, bucketName, objectName)
        % initiateMultipartUpload - Start a multipart upload of an object
        %
        %   uploadId = client.initiateMultipartUpload(bucketName, objectName)
        %   returns the id of the new multipart upload as a string. The
        %   requests for the part URLs and for the completion carry it;
        %   see getMultipartUploadUrl and completeMultipartUpload. The
        %   object appears in the bucket once the upload is completed.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
            end

            request = obj.initializeRequestMessage("PUT");
            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName), "multipart"]);
            response = obj.sendRequestWithoutBody(request, apiUri);

            if response.StatusCode == "OK"
                uploadId = string(response.Body.Data.uploadId);
            else
                obj.throwError("initiateMultipartUpload", response)
            end
        end

        function partUrl = getMultipartUploadUrl(obj, bucketName, objectName, uploadId, partNumber)
        % getMultipartUploadUrl - Get a temporary URL to which one part of a multipart upload can be sent
        %
        %   partUrl = client.getMultipartUploadUrl(bucketName, objectName, uploadId, partNumber)
        %   returns the URL as a string. A PUT of the bytes of the part to
        %   that URL stores the part, and the response carries the ETag
        %   that completeMultipartUpload needs. Part numbers start at 1.
        %   ebrains.external.webprogress.upload sends a byte range of a
        %   file this way with its Offset and NumBytes options.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
                uploadId (1,1) string {mustBeNonzeroLengthText}
                partNumber (1,1) double {mustBeInteger, mustBePositive}
            end

            request = obj.initializeRequestMessage("PUT");
            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName), ...
                "multipart", uploadId, string(partNumber)]);
            response = obj.sendRequestWithoutBody(request, apiUri);

            if response.StatusCode == "OK"
                partUrl = encodeRawUrlCharacters(response.Body.Data.url);
            else
                obj.throwError("getMultipartUploadUrl", response)
            end
        end

        function completeMultipartUpload(obj, bucketName, objectName, uploadId, partETags)
        % completeMultipartUpload - Assemble the parts of a multipart upload into the object
        %
        %   client.completeMultipartUpload(bucketName, objectName, uploadId, partETags)
        %   sends the ETags of the parts in part order, so partETags(n) is
        %   the ETag the store returned for part n. The double quotes the
        %   store puts around an ETag are removed, since the Data Proxy
        %   takes the map without them. The object is in the bucket once
        %   the request has been answered.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
                uploadId (1,1) string {mustBeNonzeroLengthText}
                partETags (1,:) string {mustBeNonzeroLengthText}
            end

            % The map is a JSON object keyed by part number. A struct cannot
            % have a field named "1", so it is built as a containers.Map.
            partNumbers = cellstr(string(1:numel(partETags)));
            etagMap = containers.Map(partNumbers, cellstr(strip(partETags, '"')));

            request = obj.initializeRequestMessage("PUT", JSONPayload=jsonencode(etagMap));
            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName), ...
                "multipart", uploadId]);
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode ~= "OK"
                obj.throwError("completeMultipartUpload", response)
            end
        end

        function renameObject(obj, bucketName, objectName, targetName, options)
        % renameObject - Rename an object of a bucket
        %
        %   client.renameObject(bucketName, objectName, targetName) gives
        %   the object the name targetName. To rename a folder, end
        %   objectName with "/". The proxy queues the rename and completes
        %   it in the background; an object of the target name is replaced.
        %
        %   client.renameObject(..., SendSuccessEmail=true) lets the proxy
        %   mail the account once the rename is done. The default is false.
        %   A rename that fails is reported by mail either way.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
                targetName (1,1) string {mustBeNonzeroLengthText}
                options.SendSuccessEmail (1,1) logical = false
            end

            % The target travels in the body, where nothing changes it, but
            % an object with such a name could not be reached afterwards,
            % since buildApiUri refuses its path.
            if hasDotSegment(split(targetName, "/"))
                error('EBRAINS:Bucket:DotSegmentInName', ...
                    ['The target name "%s" has a "." or ".." segment, so the renamed object could not ' ...
                     'be reached by its name. Give a name without "." or ".." between slashes.'], targetName)
            end

            payload = struct('rename', struct('target_name', targetName));
            requiredParams = struct('send_success_email', options.SendSuccessEmail);

            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName)], requiredParams);
            request = obj.initializeRequestMessage("PATCH", JSONPayload=jsonencode(payload));
            response = obj.sendRequest(request, apiUri);

            if ~isQueuedOrDone(response)
                obj.throwError("renameObject", response)
            end
        end

        function copyObject(obj, bucketName, objectName, targetName, options)
        % copyObject - Copy an object of a bucket to another name in the same bucket
        %
        %   client.copyObject(bucketName, objectName, targetName) writes a
        %   copy of the object under the name targetName and leaves the
        %   object itself in place. To copy a folder with everything in it,
        %   end objectName and targetName with "/". The proxy queues the
        %   copy and completes it in the background; an object of the
        %   target name is replaced.
        %
        %   client.copyObject(..., SendSuccessEmail=true) lets the proxy
        %   mail the account once the copy is done. The default is false.
        %   A copy that fails is reported by mail either way.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
                targetName (1,1) string {mustBeNonzeroLengthText}
                options.SendSuccessEmail (1,1) logical = false
            end

            % Neither name goes through the path check of buildApiUri: the
            % source is sent as one segment (see below) and the target in
            % the query. An object with such a name could not be reached
            % afterwards, so both are refused here.
            for name = [objectName, targetName]
                if hasDotSegment(split(name, "/"))
                    error('EBRAINS:Bucket:DotSegmentInName', ...
                        ['The name "%s" has a "." or ".." segment, so the copied object could not be ' ...
                         'reached by its name. Give names without "." or ".." between slashes.'], name)
                end
            end

            requiredParams = struct('name', targetName, 'send_success_email', options.SendSuccessEmail);

            % The name is sent as a single segment, with every "/" encoded
            % as %2F, unlike for the other endpoints (see objectPathSegments).
            % A trailing "/" marks a folder, and sent as a path separator it
            % would stand right before the "copy" segment, where the proxy
            % collapses the two slashes into one before it reads the name:
            % the copy then runs on an object named like the folder, which
            % does not exist, and fails. The copy endpoint signs no URL
            % with the name, so the encoded form reaches it intact.
            apiUri = obj.buildApiUri(["buckets", bucketName, objectName, "copy"], requiredParams);
            request = obj.initializeRequestMessage("PUT");
            response = obj.sendRequestWithoutBody(request, apiUri);

            if ~isQueuedOrDone(response)
                obj.throwError("copyObject", response)
            end
        end

        function deleteObject(obj, bucketName, objectName)
        % deleteObject - Delete an object of a bucket
        %
        %   client.deleteObject(bucketName, objectName) removes the object
        %   from the bucket. To delete a folder with everything in it, end
        %   objectName with "/". The proxy processes a folder deletion
        %   asynchronously: it answers 201 when the request is queued, and
        %   the objects may remain listed until it has completed.

            arguments
                obj (1,1) ebrains.bucket.api.BucketsClient
                bucketName (1,1) string {mustBeNonzeroLengthText}
                objectName (1,1) string {mustBeNonzeroLengthText}
            end

            apiUri = obj.buildApiUri(["buckets", bucketName, objectPathSegments(objectName)]);
            request = obj.initializeRequestMessage("DELETE");
            response = obj.sendRequest(request, apiUri);

            % A single object is deleted at once (200); a folder deletion is
            % queued (201), so any 2xx status is success.
            statusCode = int32(response.StatusCode);
            if statusCode < 200 || statusCode >= 300
                obj.throwError("deleteObject", response)
            end
        end
    end

    methods (Access = protected)
        function httpOptions = getDefaultHttpOptions(obj)
        % getDefaultHttpOptions - Options that end a request to a server that stopped answering
            httpOptions = matlab.net.http.HTTPOptions(DataTimeout=obj.DATA_TIMEOUT_SECONDS);
        end
    end

    methods (Static, Access = private)
        function apiUri = buildApiUri(pathSegments, requiredParams, optionalParams)
        % buildApiUri - URI of an endpoint below the Data Proxy base URL
            arguments
                pathSegments (1,:) string
                requiredParams struct = struct.empty
                optionalParams struct = struct.empty
            end

            % The HTTP client removes a "." segment from the request path,
            % and a ".." segment together with the segment before it, so
            % such a path would reach another object, or another bucket.
            if hasDotSegment(pathSegments)
                error('EBRAINS:Bucket:DotSegmentInName', ...
                    ['The request path "%s" has a "." or ".." segment, so it would reach another ' ...
                     'object or bucket than the one named. Give names without "." or ".." between slashes.'], ...
                    join(pathSegments, "/"))
            end

            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.DataProxyApiBaseUrl(), ...
                pathSegments, requiredParams, optionalParams);
        end
    end
end

function tf = hasDotSegment(segments)
% hasDotSegment - Whether any of the path segments is "." or ".."
    tf = any(segments == "." | segments == "..");
end

function tf = isQueuedOrDone(response)
% isQueuedOrDone - Whether the reply to a rename or copy means the proxy took the request
%
%   The proxy answers 201 ("Your copy is processing") when it has queued
%   the operation to complete in the background, and 200 when it is done
%   within the request. Both mean the request was accepted.
    tf = response.StatusCode == "OK" || response.StatusCode == "Created";
end

function segments = objectPathSegments(objectName)
% objectPathSegments - Path segments of an object name, one per folder level
%
%   The Data Proxy takes the rest of the request path as the object name, so
%   "/" in a name has to reach it as a path separator. Sent percent-encoded
%   within one segment, the name arrives with a literal "%2F", and the
%   temporary URL the proxy then signs is refused by the object store. A
%   trailing "/" (a folder, for rename) becomes a trailing empty segment,
%   which keeps the trailing "/" in the request path.
    segments = reshape(split(objectName, "/"), 1, []);
end

function url = encodeRawUrlCharacters(url)
% encodeRawUrlCharacters - Percent-encode characters that are not valid in a URL
%
%   The temporary URLs the Data Proxy hands out hold raw spaces, in the
%   object path and in the content-disposition query value, which a URI
%   parser rejects. A raw space or non-ASCII character is never valid in a
%   URL, so encoding it cannot change the meaning, and the object store
%   verifies the signature against the encoded form. Characters a URL may
%   hold, existing percent escapes included, are left as they are.
    url = char(url);
    validCharacters = ['A':'Z', 'a':'z', '0':'9', '-._~:/?#[]@!$&''()*+,;=%'];
    rawCharacters = unique(url(~ismember(url, validCharacters)));
    for rawCharacter = rawCharacters
        escape = sprintf('%%%02X', unicode2native(rawCharacter, 'UTF-8'));
        url = strrep(url, rawCharacter, escape);
    end
    url = string(url);
end
