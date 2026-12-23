function completeObjectList = listBucketObjects(bucketName, options)
% listBucketObjects - Get info for all objects of a bucket
%
%   Syntax:
%       S = ebrains.bucket.listBucketObjects(bucketName) returns a struct
%           array where each element contains info about a bucket object
%           (i.e a file)
%
%       S = ebrains.bucket.listBucketObjects(bucketName, Prefix=PREFIX)
%           returns only the objects whose name starts with PREFIX. A
%           dataset that shares its bucket with other datasets is addressed
%           this way, as <bucket>?prefix=<folder>/ in its repository IRI.
%
%       S = ebrains.bucket.listBucketObjects(bucketName, StartAfter=NAME)
%           returns only the objects that the listing holds after the
%           object NAME, which continues a listing that failed.
%
%   A page that times out is asked for again with half as many objects, down
%   to 100, and the pages after it keep the smaller size. When a page fails
%   for good after others have been received, the error is an
%   ebrains.bucket.IncompleteListingException, whose ObjectList property
%   holds the objects listed so far. Its help shows how to continue.
%
%   Input Arguments
%       bucketName : Name of the bucket to get object information from
%
%   Name-Value Arguments
%       Prefix      : Only list objects whose name starts with this text.
%                     Default is "", which lists every object.
%       StartAfter  : Name of the object after which the listing starts.
%                     Default is "", which starts at the first object.
%       Complete    : Request pages until one comes back empty, rather than
%                     stop at the object count of the bucket stat. The
%                     count can lag behind objects added since it was
%                     taken, in which case the last objects of a listing
%                     of several pages are left out. Costs one request
%                     more, and the stat is not requested. Default is
%                     false. A caller that deletes what the listing lacks
%                     should set it.
%       Verbose     : Print progress while the pages of the listing arrive.
%       PageSize    : Most objects to ask for in one request. Default is
%                     10000. The time of a listing grows with the objects
%                     it returns, not with the requests, so smaller pages
%                     report progress more often at little cost.
%       ProgressFcn : Function called after each page as
%                     ProgressFcn(nListed, nObjects), where nListed is the
%                     number of objects listed so far and nObjects the
%                     number the bucket reports, which is approximate and
%                     covers the whole bucket also when Prefix or
%                     StartAfter is given.
%                     nObjects is Inf when Complete is true, since the
%                     stat is not requested then. An error it throws
%                     stops the listing.
%       Client      : ebrains.bucket.api.BucketsClient that sends the
%                     requests. Meant for tests and custom clients; a
%                     default client is created otherwise.
%
%   See also ebrains.bucket.IncompleteListingException,
%   ebrains.bucket.getObjectCount, ebrains.bucket.getBucketSize

    arguments
        bucketName (1,1) string
        options.Prefix (1,1) string = ""
        options.StartAfter (1,1) string = ""
        options.Complete (1,1) logical = false
        options.Verbose (1,1) logical = false
        options.PageSize (1,1) double {mustBeInteger, mustBePositive} = 10000
        options.ProgressFcn {mustBeFunctionHandleOrEmpty} = []
        options.Client (1,1) ebrains.bucket.api.BucketsClient = ebrains.bucket.api.BucketsClient()
    end

    client = options.Client;

    % The stat endpoint reports the object count in one request, which is
    % what tells the paging loop below when the listing is complete. With a
    % prefix or a start object the count is an upper bound, because it
    % covers the whole bucket, and the listing ends on the first empty page
    % instead.
    if options.Complete
        nTotalObjects = Inf;
    else
        bucketStat = client.getBucketStat(bucketName);
        nTotalObjects = bucketStat.objects_count;
    end

    pageSize = options.PageSize;
    marker = options.StartAfter;

    finished = false;
    completeObjectList = struct.empty;

    tBegin = tic;
    while ~finished

        if options.Verbose
            fprintf('Sending request for bucket objects... ')
        end

        % The first page has a marker only when StartAfter is given; later
        % pages start after the last object of the page before.
        queryParameters = struct();
        if options.Prefix ~= ""
            queryParameters.prefix = options.Prefix;
        end
        if marker ~= ""
            queryParameters.marker = marker;
        end

        try
            [objectList, pageSize] = listPage(client, bucketName, queryParameters, pageSize, options.Verbose);
        catch requestError
            if isempty(completeObjectList)
                rethrow(requestError)
            end
            throw(ebrains.bucket.IncompleteListingException(requestError, completeObjectList))
        end

        if isempty(completeObjectList)
            completeObjectList = objectList;
        else
            completeObjectList = cat(1, completeObjectList, objectList);
        end

        if options.Verbose && isfinite(nTotalObjects)
            fprintf('Retrieved %d/%d objects.\n', numel(completeObjectList), nTotalObjects)
        elseif options.Verbose
            fprintf('Retrieved %d objects.\n', numel(completeObjectList))
        end
        if ~isempty(options.ProgressFcn)
            options.ProgressFcn(numel(completeObjectList), nTotalObjects)
        end

        % The data proxy returns fewer objects per page than requested, so
        % a short page does not mean the last one. The listing is complete
        % when it holds as many objects as the bucket reports, or when a
        % page comes back empty.
        if isempty(objectList)
            finished = true;
        else
            marker = objectList(end).name;
            finished = numel(completeObjectList) >= nTotalObjects;
        end
    end

    tElapsed = toc(tBegin);
    if options.Verbose
        fprintf('Retrieved %d objects in %.2f seconds.\n', ...
            numel(completeObjectList), tElapsed )
    end
end

function [objectList, pageSize] = listPage(client, bucketName, queryParameters, pageSize, verbose)
% listPage - List one page, with fewer objects when the request times out
%
%   The pageSize returned is the one that was answered in time. The time of
%   a request grows with the objects on the page, so a page that takes the
%   server longer than the time limit can succeed when it is smaller, and
%   fails again when it is repeated unchanged.

    % Smallest page to reduce to. A PageSize below it is used as given.
    minPageSize = 100;

    objectList = [];
    isListed = false;
    while ~isListed
        canReducePage = pageSize > minPageSize;
        queryParameters.limit = pageSize;
        queryArguments = namedargs2cell(queryParameters);
        try
            page = client.listObjects(bucketName, queryArguments{:}, RetryAfterTimeout=~canReducePage);
            objectList = page.objects;
            isListed = true;
        catch requestError
            if ~(canReducePage && isTimeout(requestError))
                rethrow(requestError)
            end
            pageSize = max(minPageSize, ceil(pageSize/2));
            if verbose
                fprintf('Timed out. Asking for %d objects instead... ', pageSize)
            end
        end
    end
end

function tf = isTimeout(requestError)
% isTimeout - Whether a page took longer than the gateway or this client waits
    timeoutIds = ["EBRAINS:Bucket:listObjects:GatewayTimeout", "MATLAB:webservices:Timeout"];
    tf = ismember(requestError.identifier, timeoutIds);
end

function mustBeFunctionHandleOrEmpty(value)
% mustBeFunctionHandleOrEmpty - Validate that a value is a function handle or empty
    if ~isempty(value) && ~isa(value, 'function_handle')
        error('EBRAINS:Bucket:InvalidProgressFcn', 'ProgressFcn must be a function handle.')
    end
end
