function url = IdmApiBaseUrl(options)
%IdmApiBaseUrl - Base URL of the EBRAINS Identity Management REST API
%   URL = ebrains.common.constant.IdmApiBaseUrl() returns the base URL,
%   with a trailing slash, that the Identity Management API client
%   prepends to its endpoint paths, for the environment of the
%   Environment preference.
%
%   URL = ebrains.common.constant.IdmApiBaseUrl(Environment=ENVIRONMENT)
%   also specifies the environment. ENVIRONMENT must be "prod" or "int".
%
%   See also ebrains.useEnvironment, ebrains.common.enum.Environment,
%   ebrains.idm.api.TeamsClient

    arguments
        options.Environment (1,1) ebrains.common.enum.Environment = ...
            ebrains.getpref("Environment")
    end

    url = "https://" + options.Environment.IdmHost + "/";
end
