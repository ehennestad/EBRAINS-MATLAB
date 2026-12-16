function message = otherEnvironmentRefusal(environment)
% otherEnvironmentRefusal - Why a virtual bucket cannot be used in the current environment, or ""
%
%   message = ebrains.bucket.internal.metadata.otherEnvironmentRefusal(
%   environment) returns "" when environment, the one a virtual bucket
%   belongs to, is the current one (see ebrains.useEnvironment). Otherwise
%   it returns a message that names both. Two environments can have a
%   bucket of the same name with different objects, so a listing made in
%   the other environment would delete placeholders whose objects exist.
%
%   See also ebrains.bucket.internal.metadata.otherBucketRefusal

    arguments
        environment (1,1) ebrains.common.enum.Environment
    end

    message = "";
    currentEnvironment = ebrains.getpref("Environment");
    if environment ~= currentEnvironment
        message = sprintf("The folder is a virtual bucket of the ""%s"" environment, and the current " + ...
            "environment is ""%s"". Run ebrains.useEnvironment(""%s"") to use the folder.", ...
            environment.Name, currentEnvironment.Name, environment.Name);
    end
end
