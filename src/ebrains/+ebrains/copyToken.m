function copyToken()
%copyToken - Copy the EBRAINS access token to the clipboard
%   ebrains.copyToken() copies the access token of the current login to
%   the system clipboard, for use outside MATLAB, such as in the
%   Authorization header of a request sent from a terminal.
%
%   The token comes from the token client that
%   ebrains.iam.getTokenClient returns, so a login opens in the browser
%   when there is no active token, and a token that has expired is
%   renewed before it is copied. The token client is that of the
%   environment that the Environment preference names (see
%   ebrains.useEnvironment).
%
%   The token gives access to EBRAINS in your name until it expires, and
%   it stays on the clipboard until something else is copied.
%
%   See also getTokenInfo, login, useEnvironment,
%   ebrains.iam.getTokenClient, ebrains.iam.OidcTokenClient

    tokenClient = ebrains.iam.getTokenClient();
    tokenClient.copyTokenToClipboard()
end
