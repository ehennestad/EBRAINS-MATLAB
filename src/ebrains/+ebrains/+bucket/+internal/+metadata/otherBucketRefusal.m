function message = otherBucketRefusal(info, bucketName, prefix)
% otherBucketRefusal - Why a folder cannot be used for a bucket, or ""
%
%   message = ebrains.bucket.internal.metadata.otherBucketRefusal(info,
%   bucketName, prefix) returns "" when info, as readBucketInfo returns
%   it, is empty or names bucketName, prefix and the current environment
%   (see ebrains.useEnvironment). Otherwise it returns a message that says
%   which bucket or environment the folder belongs to: a sync or a listing
%   of another one would mix the objects of two buckets in it.
%
%   See also ebrains.bucket.internal.metadata.otherEnvironmentRefusal

    arguments
        info struct
        bucketName (1,1) string
        prefix (1,1) string
    end

    message = "";
    prefix = ebrains.bucket.internal.normalizePrefix(prefix);
    if isempty(info)
        return
    end
    if info.BucketName ~= bucketName || info.Prefix ~= prefix
        message = "The folder is a virtual bucket of " + describe(info.BucketName, info.Prefix) + ...
            ", not of " + describe(bucketName, prefix) + ".";
        return
    end
    message = ebrains.bucket.internal.metadata.otherEnvironmentRefusal(info.Environment);
end

function text = describe(bucketName, prefix)
    text = "bucket """ + bucketName + """";
    if prefix ~= ""
        text = text + ", folder """ + prefix + """";
    end
end
