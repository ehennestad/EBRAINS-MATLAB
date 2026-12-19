function url = IdmApiBaseUrl()
%IdmApiBaseUrl - Base URL of the EBRAINS Identity Management REST API
%   URL = ebrains.common.constant.IdmApiBaseUrl() returns the base URL,
%   with a trailing slash, that the Identity Management API client
%   prepends to its endpoint paths.
%
%   See also ebrains.idm.api.TeamsClient

    url = "https://idm.ebrains.eu/";
end
