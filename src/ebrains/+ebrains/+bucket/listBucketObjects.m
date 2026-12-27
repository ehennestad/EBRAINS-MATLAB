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
%   to 100, and the pages after it keep the smaller size. The Data Proxy
%   returns at most 1000 objects on a page, so a larger PageSize is reduced
%   to 500 first. When a page fails for good after others have been
%   received, the error is an ebrains.bucket.IncompleteListingException,
%   whose ObjectList property holds the objects listed so far. Its help
%   shows how to continue.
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
%       ProgressFcn : Function called after each page, and after each
%                     request that timed out, as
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
    % prefix or a start object the listing holds a part of the objects the
    % count covers, and ends on the first empty page instead.
    if options.Complete
        nTotalObjects = Inf;
    else
        bucketStat = client.getBucketStat(bucketName);
        nTotalObjects = bucketStat.objects_count;
    end

    % Smallest page to reduce to after a timeout. A PageSize below it is
    % used as given.
    minPageSize = 100;
    % Most objects the Data Proxy returns on a page, whatever limit the
    % request has. Half of a larger limit would ask for the same page.
    maxServedPageSize = 1000;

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
        queryArguments = namedargs2cell(queryParameters);

        canReducePage = pageSize > minPageSize;
        try
            [objectList, isTimedOut] = listPage(client, bucketName, queryArguments, pageSize, canReducePage);
        catch requestError
            if isempty(completeObjectList)
                rethrow(requestError)
            end
            throw(ebrains.bucket.IncompleteListingException(requestError, completeObjectList))
        end

        if isTimedOut
            % The time of a request grows with the objects on the page, so
            % the page is asked for again from the same marker with fewer.
            pageSize = max(minPageSize, ceil(min(pageSize, maxServedPageSize)/2));
            if options.Verbose
                fprintf('Timed out. Asking for %d objects instead.\n', pageSize)
            end
        else
            % jsondecode gives [] for the empty JSON array of an empty
            % page. Only a page with objects is added, so that a listing
            % without objects stays an empty struct array.
            if ~isempty(objectList)
                if isempty(completeObjectList)
                    completeObjectList = objectList;
                else
                    completeObjectList = cat(1, completeObjectList, objectList);
                end
            end

            if options.Verbose && isfinite(nTotalObjects)
                fprintf('Retrieved %d/%d objects.\n', numel(completeObjectList), nTotalObjects)
            elseif options.Verbose
                fprintf('Retrieved %d objects.\n', numel(completeObjectList))
            end

            % The data proxy returns fewer objects per page than requested,
            % so a short page does not mean the last one. The listing is
            % complete when it holds as many objects as the bucket reports,
            % or when a page comes back empty.
            if isempty(objectList)
                finished = true;
            else
                marker = objectList(end).name;
                finished = numel(completeObjectList) >= nTotalObjects;
            end
        end

        % Called outside the try block, so that an error of ProgressFcn
        % stops the listing as it is. After a timeout the count is
        % unchanged; the call lets a caller cancel a listing whose
        % requests keep timing out.
        if ~isempty(options.ProgressFcn)
            options.ProgressFcn(numel(completeObjectList), nTotalObjects)
        end
    end

    tElapsed = toc(tBegin);
    if options.Verbose
        fprintf('Retrieved %d objects in %.2f seconds.\n', ...
            numel(completeObjectList), tElapsed )
    end
end

function [objectList, isTimedOut] = listPage(client, bucketName, queryArguments, pageSize, canReducePage)
% listPage - List one page, or report that the request timed out
%
%   isTimedOut is true when the request timed out and canReducePage says
%   that the caller can ask for fewer objects; objectList is empty then. A
%   request that takes the server longer than the time limit fails again
%   when it is repeated unchanged, so it is sent again by the client only
%   when the page cannot be reduced. Any other failure is an error.

    objectList = [];
    isTimedOut = false;
    try
        page = client.listObjects(bucketName, queryArguments{:}, limit=pageSize, ...
            RetryAfterTimeout=~canReducePage);
        objectList = page.objects;
    catch requestError
        if ~(canReducePage && isTimeout(requestError))
            rethrow(requestError)
        end
        isTimedOut = true;
    end
end

function tf = isTimeout(requestError)
% isTimeout - Whether a request ended in a 504 or in a timeout of this client
%
%   MATLAB raises MATLAB:webservices:Timeout both when no data arrives in
%   time and when the connection is not made in time, so a connection that
%   fails in that way reduces the page as well.
    timeoutIds = ["EBRAINS:Bucket:listObjects:GatewayTimeout", "MATLAB:webservices:Timeout"];
    tf = ismember(requestError.identifier, timeoutIds);
end

function mustBeFunctionHandleOrEmpty(value)
% mustBeFunctionHandleOrEmpty - Validate that a value is a function handle or empty
    if ~isempty(value) && ~isa(value, 'function_handle')
        error('EBRAINS:Bucket:InvalidProgressFcn', 'ProgressFcn must be a function handle.')
    end
end
