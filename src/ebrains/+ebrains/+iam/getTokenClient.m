function tokenClient = getTokenClient(options)
%getTokenClient - Get the token client that holds the EBRAINS token
%   tokenClient = ebrains.iam.getTokenClient() returns the token client
%   to use for authenticated requests. The client credentials client is
%   returned when it can supply a valid access token. Otherwise the device
%   flow client is returned, after logging in through the browser when it
%   has no active token.
%
%   tokenClient = ebrains.iam.getTokenClient(Interactive=false) never
%   logs in. It returns the client credentials client when it can supply
%   a valid access token, the device flow client when it has an active
%   token, and [] otherwise. The API clients call it this way unless the
%   AutoLogin preference is true, so that a request is sent without a
%   token when none is available.
%
%   tokenClient = ebrains.iam.getTokenClient(AutoRenew=TF) also specifies
%   whether an expired device flow token is renewed with its refresh
%   token before a login is considered. The renewal needs no user
%   interaction. The default is the AutoRenew preference (see
%   ebrains.getpref).
%
%   The token clients are stored per environment, and the one returned is
%   that of the environment the Environment preference names (see
%   ebrains.useEnvironment).
%
%   A token given through the EBRAINS_TOKEN environment variable is held
%   by the client credentials client, which cannot renew it. Once such a
%   token has expired the device flow client is used instead, so that
%   logging in with ebrains.login takes effect. The token is used in
%   whichever environment is current, also when the other one issued it.
%
%   Set the environment variable
%   EBRAINS_MATLAB_FORCE_CLIENT_CREDENTIALS_OAUTH_FLOW to "true" to never
%   use the device flow client. When the client credentials client cannot
%   supply a token, ebrains.iam.getTokenClient then raises an error, also
%   with Interactive=false: a job that forces this flow is meant to
%   authenticate with its credentials, and a request sent without a token
%   would fail with advice to log in through the device flow instead.
%
%   See also ebrains.login, ebrains.logout, ebrains.copyToken,
%   ebrains.getTokenInfo, ebrains.getpref, ebrains.useEnvironment,
%   OidcTokenClient, DeviceFlowTokenClient, ClientCredentialsFlowTokenClient

    arguments
        options.Interactive (1,1) logical = true
        options.AutoRenew (1,1) logical = ebrains.getpref("AutoRenew")
    end

    tokenClient = ebrains.iam.ClientCredentialsFlowTokenClient.instance();
    if tokenClient.canProvideToken()
        return
    end

    forceClientCredentialsFlow = getenv('EBRAINS_MATLAB_FORCE_CLIENT_CREDENTIALS_OAUTH_FLOW');
    if strcmpi(forceClientCredentialsFlow, "true")
        error(...
            'EBRAINS:IAM:Unauthenticated', ...
            ['The Client Credentials token client does not have an active access token. ', ...
            'Please run ebrains.login using "Client Credentials" flow type and try again.'])
    end

    % Fall back to use DeviceFlowTokenClient
    tokenClient = ebrains.iam.DeviceFlowTokenClient.instance();

    % Renewing before hasActiveToken below means a token that is renewed
    % raises no warning that it has expired.
    if options.AutoRenew
        try
            tokenClient.tryRenewToken();
        catch exception
            % The renewal is a convenience: when it fails, for example
            % because the identity provider cannot be reached, the client
            % is left without an active token and is handled below like
            % any other. A request that needs no token then still goes out.
            warning("EBRAINS:IAM:RenewalFailed", ...
                "Could not renew the EBRAINS access token: %s", exception.message)
        end
    end

    if ~tokenClient.hasActiveToken()
        if ~options.Interactive
            tokenClient = [];
            return
        end
        tokenClient.authenticate()
    end

    % A login that completes without a valid token leaves nothing to
    % authenticate a request with.
    if ~tokenClient.hasActiveToken()
        error(...
            'EBRAINS:IAM:NoActiveToken', ...
            ['Did not find a token client with an active access token. ', ...
            'Please run ebrains.login and try again'])
    end
end
