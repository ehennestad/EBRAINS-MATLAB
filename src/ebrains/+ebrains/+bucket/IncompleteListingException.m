classdef (Sealed) IncompleteListingException < MException
% IncompleteListingException - Error of a bucket listing that stopped before it was complete
%
%   ebrains.bucket.listBucketObjects throws this exception when the request
%   for a page fails after other pages have been received. The identifier is
%   the one of the failed request, such as
%   EBRAINS:Bucket:listObjects:GatewayTimeout, ObjectList holds the
%   objects of the pages that were received, and RequestError is the error
%   of the failed request.
%
%   To list the rest, call ebrains.bucket.listBucketObjects again with
%   StartAfter and with the Prefix and Complete options of the first call.
%
%   Example:
%       try
%           objects = ebrains.bucket.listBucketObjects("my-bucket");
%       catch exception
%           if ~isa(exception, "ebrains.bucket.IncompleteListingException")
%               rethrow(exception)
%           end
%           firstObjects = exception.ObjectList;
%           otherObjects = ebrains.bucket.listBucketObjects("my-bucket", ...
%               StartAfter=firstObjects(end).name);
%           objects = [firstObjects; otherObjects];
%       end
%
%   When the error was not caught, MException.last returns it at the
%   command line.
%
%   See also ebrains.bucket.listBucketObjects, MException

    properties (SetAccess = immutable)
        % ObjectList - Objects listed before the failure, as listBucketObjects returns them
        ObjectList (:,1) struct
        % RequestError - Error of the request that failed, with its own stack
        RequestError MException
    end

    methods
        function obj = IncompleteListingException(requestError, objectList)
        % IncompleteListingException - Create the exception from the error of the failed request
        %
        %   exception = ebrains.bucket.IncompleteListingException(requestError, objectList)
        %   takes the identifier and the message of requestError, and adds
        %   to the message how to continue after the last of the objects.
        %   requestError is kept in the RequestError property.

            arguments
                requestError (1,1) MException
                objectList (:,1) struct {mustBeNonempty}
            end

            message = sprintf(['%s\nThe listing stopped after %d objects, which are in the ObjectList ' ...
                'property of this error. To list the rest, call ebrains.bucket.listBucketObjects ' ...
                'with the same Prefix and StartAfter="%s".'], ...
                requestError.message, numel(objectList), objectList(end).name);

            obj@MException(requestError.identifier, '%s', message);
            obj.ObjectList = objectList;
            obj.RequestError = requestError;
        end
    end
end
