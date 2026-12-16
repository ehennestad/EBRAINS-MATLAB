function info = getTokenInfo()
%getTokenInfo - Get the claims of the current EBRAINS access token
%   info = ebrains.getTokenInfo() returns the payload of the access token
%   of the current login as a struct with one field for each claim. The
%   claims are what the EBRAINS identity provider states about the token
%   and the account it was issued to, such as exp, the time the token
%   expires in seconds since 1 January 1970 UTC.
%
%   The token comes from the token client that
%   ebrains.iam.getTokenClient returns, so a login opens in the browser
%   when there is no active token, and a token that has expired is
%   renewed first. The token client is that of the environment that the
%   Environment preference names (see ebrains.useEnvironment).
%
%   The claims are decoded from the token held in MATLAB. The signature
%   of the token is not verified.
%
%   Example:
%       info = ebrains.getTokenInfo();
%       expiryTime = datetime(info.exp, ...
%           ConvertFrom="posixtime", TimeZone="UTC")
%
%   See also copyToken, login, useEnvironment, ebrains.iam.getTokenClient

    tokenClient = ebrains.iam.getTokenClient();
    info = ebrains.internal.decode_jwt(tokenClient.AccessToken);
end
