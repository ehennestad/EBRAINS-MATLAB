classdef (Abstract) OidcTokenClient < handle & matlab.mixin.CustomDisplay
%OidcTokenClient - Base class for the EBRAINS OIDC token clients
%   OidcTokenClient holds an access token for the EBRAINS identity
%   provider and refreshes it when it expires. It cannot be created
%   directly. Use the INSTANCE method of a subclass, each of which
%   implements one authentication flow, or call ebrains.login and
%   ebrains.iam.getTokenClient.
%
%   A token found in the EBRAINS_TOKEN environment variable is loaded
%   when a client is created. Such a token cannot be renewed by the
%   toolbox, which holds no credentials of its own for it: once it
%   expires, a valid token has to be given the same way, or one of the
%   flows has to log in. A value that is not a readable token is reported
%   and ignored, leaving a client that has no token.
%
%   OidcTokenClient functions:
%       authenticate         - Fetch a token, or refresh the active one
%       hasActiveToken       - Whether the access token is still valid
%       canAuthenticate      - Whether the client has held a token before
%       tryRenewToken        - Renew an expired access token without a login
%       getFlowName          - Name of the authentication flow
%       getAuthHeaderField   - Authorization header for matlab.net.http
%       getWebOptions        - weboptions carrying the Authorization header
%       copyTokenToClipboard - Copy the access token to the clipboard
%       reset                - Delete a stored singleton client
%       resetAll             - Delete every stored singleton client
%
%   A client logs in to the identity provider of the environment that
%   the Environment preference named when the client was created
%   (iam.ebrains.eu for "prod", iam-int.ebrains.eu for "int"). The stored
%   singleton clients are kept per environment, so the INSTANCE method of
%   a subclass returns the client of the current environment.
%
%   OidcTokenClient properties:
%       ClientId    - OIDC client id the client authenticates as
%       Environment - EBRAINS environment the client logs in to
%       Scope       - Scopes requested with the token
%       AccessToken - The access token, fetched or refreshed on demand
%       ExpiresIn   - Time left until the access token expires
%
%   See also ebrains.login, getTokenClient,
%   DeviceFlowTokenClient, ClientCredentialsFlowTokenClient,
%   ebrains.iam.enum.Scope

% Developer note:
%   Every request to the identity provider goes through one of the
%   protected request methods (requestOpenIdConfiguration, requestToken),
%   the only dialog of this class through showErrorDialog, and the
%   clipboard through writeToClipboard, so that a test double can answer
%   them without a network, a display or the clipboard of the session.

    properties (Abstract, Constant)
        FLOW_NAME (1,1) string  % Display name of the authentication flow
    end

    properties (SetAccess = private)
        ClientId (1,1) string  % OIDC client id the client authenticates as
        Environment (1,1) ebrains.common.enum.Environment = "prod"  % EBRAINS environment the client logs in to
    end

    properties
        Scope = [ enumeration('ebrains.iam.enum.Scope').Name ]  % Scopes requested with the token
    end

    properties (Dependent, SetAccess = private)
        AccessToken  % The access token, fetched or refreshed on demand
        ExpiresIn    % Time left until the access token expires
    end

    properties (Access = protected)
        OpenIdConfig
    end

    % A token and the moment it expires belong together: a client whose
    % expiry does not match its token either treats an expired token as
    % live or renews a good one. They are private so that every flow goes
    % through storeToken, storeRefreshToken and clearRefreshToken below,
    % which can only set them as a pair.
    properties (Access = private)
        AccessToken_ (1,1) string = missing
        RefreshToken (1,1) string
        AccessTokenExpiresAt
        RefreshTokenExpiresAt
    end

    properties (Access = private)
        LastWarnTime uint64 = 0
        % Kept apart from LastWarnTime, so that a warning that the token
        % expires soon does not hold back the warning that it has expired.
        LastExpiredWarnTime uint64 = 0
    end

    properties (Constant, Access = protected)
        WELL_KNOWN_CONFIGURATION_ENDPOINT = ...
            ".well-known/openid-configuration"
    end

    properties (Constant, Hidden)
        % Seconds a login request to the identity provider may take to
        % connect and respond. The weboptions default of 5 seconds is short
        % enough for a slow connection to make a login fail, while a much
        % longer wait delays the error when the server is unreachable.
        REQUEST_TIMEOUT_SECONDS = 10
    end

    methods (Abstract, Access = protected)
        fetchToken(obj)
        %fetchToken - Fetch a token with the flow of the subclass
    end

    methods
        function flowName = getFlowName(obj)
        %getFlowName - Name of the authentication flow
        %   flowName = getFlowName(OBJ) returns the display name of the flow
        %   the client implements, such as "Device Flow".

            flowName = obj.FLOW_NAME;
        end

        function authenticate(obj)
        %AUTHENTICATE - Fetch a token, or refresh the active one
        %   AUTHENTICATE(OBJ) runs the authentication flow of the client
        %   when it has no active token, and refreshes the token otherwise.

            if ~obj.hasActiveToken()
                obj.fetchToken()
            else
                obj.refreshToken()
            end
        end
    end

    methods (Access = protected)
        function obj = OidcTokenClient(clientId)
            % The OpenID configuration is fetched on the first token request
            % rather than here, so that creating a client needs no network.
            obj.tryLoadTokenFromEnvironment()
            obj.ClientId = clientId;
            obj.Environment = ebrains.getpref("Environment");
        end

        function tryLoadTokenFromEnvironment(obj)
        %tryLoadTokenFromEnvironment - Load the access token from EBRAINS_TOKEN

            if ~isenv('EBRAINS_TOKEN') || strlength(getenv('EBRAINS_TOKEN')) == 0
                return
            end

            % A token given this way arrives without the lifetime that
            % storeToken takes, so the pair is completed by reading the
            % expiry out of the token itself.
            obj.AccessToken_ = string(getenv('EBRAINS_TOKEN'));

            try
                obj.decodeTokenExpiryTime()
            catch cause
                % A value that is not a readable token is dropped rather
                % than kept. A client is created on the way to every
                % request, so keeping it would fail each of them with the
                % error of whichever step tripped over the value, and that
                % error does not name the variable the value came from.
                % Dropped, it leaves a client that simply has no token,
                % which one of the flows can still log in.
                obj.AccessToken_ = missing;
                obj.AccessTokenExpiresAt = [];

                warnState = warning('off', 'backtrace');
                warningCleanup = onCleanup(@() warning(warnState));
                warning("EBRAINS:IAM:InvalidEnvironmentToken", ...
                    "The EBRAINS_TOKEN environment variable does not hold a " + ...
                    "readable access token, and was ignored: %s", cause.message)
            end
        end

        function config = getOpenIdConfig(obj)
        %getOpenIdConfig - The OpenID configuration, fetched once on first use
            if isempty(obj.OpenIdConfig)
                % The client logs in to the environment it was made for,
                % also when the preference has changed since.
                iamBaseUrl = ebrains.common.constant.IamBaseUrl(Environment=obj.Environment);
                obj.OpenIdConfig = obj.requestOpenIdConfiguration( ...
                    iamBaseUrl + obj.WELL_KNOWN_CONFIGURATION_ENDPOINT);
            end
            config = obj.OpenIdConfig;
        end

        function config = requestOpenIdConfiguration(obj, configurationUrl)
        %requestOpenIdConfiguration - Fetch the OpenID configuration from its URL

            arguments
                obj (1,1) ebrains.iam.OidcTokenClient
                configurationUrl (1,1) string
            end
            options = weboptions(Timeout=obj.REQUEST_TIMEOUT_SECONDS);
            config = webread(configurationUrl, options);
        end

        function tokenResponse = requestToken(obj, formFields)
        %requestToken - Post form fields to the token endpoint

            arguments
                obj (1,1) ebrains.iam.OidcTokenClient
                formFields (1,:) cell
            end
            options = weboptions(Timeout=obj.REQUEST_TIMEOUT_SECONDS);
            tokenResponse = webwrite(obj.getOpenIdConfig().token_endpoint, formFields{:}, options);
        end

        function showErrorDialog(~, titleMessage, errorMessage)
        %showErrorDialog - Show an error in a dialog box
            errordlg(errorMessage, titleMessage);
        end

        function writeToClipboard(~, text)
        %writeToClipboard - Put text on the system clipboard

            clipboard("copy", text)
        end

        function storeToken(obj, accessToken, expiresInSeconds)
        %storeToken - Record an access token and when it expires
        %   storeToken(OBJ,accessToken,expiresInSeconds) stores the token a
        %   flow obtained together with the moment it expires, which the
        %   identity provider gives as a lifetime in seconds.

            arguments
                obj (1,1) ebrains.iam.OidcTokenClient
                accessToken (1,1) string
                expiresInSeconds (1,1) double
            end

            obj.AccessToken_ = accessToken;
            obj.AccessTokenExpiresAt = datetime("now") + seconds(expiresInSeconds);
        end

        function storeRefreshToken(obj, refreshToken, expiresInSeconds)
        %storeRefreshToken - Record a refresh token and when it expires
        %   storeRefreshToken(OBJ,refreshToken,expiresInSeconds) stores the
        %   refresh token with the moment it expires. Leave out
        %   expiresInSeconds, or pass [], when the lifetime is not known.

            arguments
                obj (1,1) ebrains.iam.OidcTokenClient
                refreshToken (1,1) string
                expiresInSeconds double {mustBeScalarOrEmpty} = []
            end

            obj.RefreshToken = refreshToken;
            if isempty(expiresInSeconds)
                obj.RefreshTokenExpiresAt = [];
            else
                obj.RefreshTokenExpiresAt = datetime("now") + seconds(expiresInSeconds);
            end
        end

        function storeRefreshTokenFromResponse(obj, tokenResponse)
        %storeRefreshTokenFromResponse - Record the refresh token of a token endpoint reply
        %   storeRefreshTokenFromResponse(OBJ,tokenResponse) stores the
        %   refresh_token field of the reply. Its lifetime comes from
        %   refresh_expires_in, a field of the EBRAINS identity provider
        %   that OAuth 2.0 does not define. Without that field the expiry
        %   is left unknown, and the identity provider decides whether the
        %   token is still valid when it is sent.

            arguments
                obj (1,1) ebrains.iam.OidcTokenClient
                tokenResponse (1,1) struct
            end

            if isfield(tokenResponse, "refresh_expires_in")
                obj.storeRefreshToken(tokenResponse.refresh_token, tokenResponse.refresh_expires_in)
            else
                obj.storeRefreshToken(tokenResponse.refresh_token)
            end
        end

        function clearRefreshToken(obj)
        %clearRefreshToken - Record that the client holds no refresh token
        %   A flow that does not issue one, such as the client credentials
        %   flow, calls this so that the refresh token of an earlier flow
        %   is not sent on its behalf.

            obj.RefreshToken = missing;
            obj.RefreshTokenExpiresAt = [];
        end

        function decodeTokenExpiryTime(obj)
        %decodeTokenExpiryTime - Read the expiry time out of the access token

            obj.AccessTokenExpiresAt = ...
                ebrains.internal.get_token_expiration(obj.AccessToken_);
            obj.AccessTokenExpiresAt.TimeZone = '';
        end

        function tf = isTokenActive(obj)
        %isTokenActive - Whether the access token is valid, without warning
        %   The check behind hasActiveToken, for callers that ask about the
        %   state a client is in rather than about using its token, and that
        %   would otherwise warn once per request.

            tf = ~ismissing(obj.AccessToken_) ...
                && ~ismissing(obj.ExpiresIn) ...
                && obj.ExpiresIn > seconds(0);
        end

        function refreshToken(obj)
        %refreshToken - Refresh the access token using the refresh token

            % Without a refresh token there is nothing to refresh with, so
            % the flow of the subclass fetches a token instead. That leaves
            % the client with a fresh token, so the refresh below is done:
            % running it anyway would spend the new refresh token on a
            % second round trip, and would report a failure of that request
            % as a failed refresh although the login itself succeeded.
            if ~obj.hasRefreshToken()
                obj.fetchToken()
                return
            end

            try
                obj.requestTokenWithRefreshToken()

                % Log success
                disp("Access token successfully refreshed.");

            catch ME
                titleMessage = "Token Refresh Failed";
                switch ME.identifier
                    case 'MATLAB:webservices:HTTP400StatusCodeError'
                        % Re-authenticate if refresh token is invalid
                        obj.fetchToken()
                    otherwise
                        obj.showErrorDialog(titleMessage, ME.message);
                        throwAsCaller(ME);
                end
            end
        end
    end

    methods (Access = private)
        function requestTokenWithRefreshToken(obj)
        %requestTokenWithRefreshToken - Replace the tokens with ones fetched with the refresh token
            tokenResponse = obj.requestToken({ ...
                "grant_type", "refresh_token", ...
                "client_id", obj.ClientId, ...
                "refresh_token", obj.RefreshToken ...
                });

            obj.storeToken(tokenResponse.access_token, tokenResponse.expires_in)

            % The identity provider may leave refresh_token out of the reply,
            % and the refresh token that was sent then stays in use
            % (RFC 6749, section 6).
            if isfield(tokenResponse, "refresh_token")
                obj.storeRefreshTokenFromResponse(tokenResponse)
            end
        end

        function tf = hasRefreshToken(obj)
        %hasRefreshToken - Whether the client holds a refresh token
            tf = ~ismissing(obj.RefreshToken) && obj.RefreshToken ~= "";
        end
    end

    methods (Access = protected) % CustomDisplay override
        function groups = getPropertyGroups(obj)
        %getPropertyGroups - Display the properties with the token masked

            propNames = properties(obj);

            s = struct();
            for i = 1:numel(propNames)
                if strcmp(propNames{i}, 'AccessToken')
                    s.(propNames{i}) = categorical({'********'});
                else
                    s.(propNames{i}) = obj.(propNames{i});
                end
            end

            groups = matlab.mixin.util.PropertyGroup(s);
        end
    end

    methods
        function opts = getWebOptions(obj, opts)
        %getWebOptions - weboptions carrying the Authorization header
        %   OPTS = getWebOptions(OBJ) returns a weboptions object whose header
        %   fields carry the bearer token of the client, for use with webread
        %   and webwrite.
        %
        %   OPTS = getWebOptions(OBJ,OPTS) adds the header to the given
        %   weboptions object instead of a new one.

            arguments
                obj
                opts weboptions = weboptions
            end

            opts.HeaderFields = [ opts.HeaderFields, ...
                "Authorization", sprintf("Bearer %s", obj.AccessToken)];
        end

        function authField = getAuthHeaderField(obj)
        %getAuthHeaderField - Authorization header for matlab.net.http
        %   authField = getAuthHeaderField(OBJ) returns an AuthorizationField
        %   carrying the bearer token of the client, for use in a
        %   matlab.net.http.RequestMessage.

            authField = matlab.net.http.field.AuthorizationField(...
                'Authorization', sprintf('Bearer %s', obj.AccessToken));
        end

        function tf = hasActiveToken(obj)
        %hasActiveToken - Whether the access token is still valid
        %   TF = hasActiveToken(OBJ) is true when the client holds an access
        %   token that has not expired. A warning is issued when the token
        %   has expired or expires within the hour, at most once every 10
        %   minutes for each of the two.

            tf = obj.isTokenActive();

            if ~ismissing(obj.AccessToken_) && ~ismissing(obj.ExpiresIn)
                warnState = warning('off', 'backtrace');
                warningCleanup = onCleanup(@() warning(warnState));
                if obj.ExpiresIn < 0
                    % Requests that need no token are sent while the token is
                    % expired, and each of them asks, so the warning is
                    % limited the same way as the one below.
                    if toc(obj.LastExpiredWarnTime) > 60*10 % 10 minutes
                        warning("EBRAINS:IAM:TokenExpired", ...
                            "EBRAINS Access token expired %d minutes ago.", abs(round(seconds(obj.ExpiresIn)/60)))
                        obj.LastExpiredWarnTime = tic;
                    end
                elseif obj.ExpiresIn < seconds(3600)
                    elapsed = toc(obj.LastWarnTime);
                    if elapsed > 60*10 % 10 minutes
                        warning("EBRAINS:IAM:TokenExpiresSoon", ...
                            "EBRAINS Access token expires in %d minutes", round(seconds(obj.ExpiresIn)/60))
                        obj.LastWarnTime = tic;
                    end
                end
            end
        end

        function tf = canAuthenticate(obj)
        %canAuthenticate - Whether the client has held a token before
        %   TF = canAuthenticate(OBJ) is true when the client has an access
        %   token, expired or not. A client that authenticated once is
        %   assumed to be able to do so again.

            tf = ~ismissing(obj.AccessToken_);
        end

        function isActive = tryRenewToken(obj)
        %tryRenewToken - Renew an expired access token without a login
        %   isActive = tryRenewToken(OBJ) fetches a new access token with
        %   the refresh token when the access token has expired, and
        %   returns whether the client holds an active access token
        %   afterwards. Unlike AUTHENTICATE it never starts a login: a
        %   client without a refresh token, or whose refresh token the
        %   identity provider refuses, is left without an active token.
        %   A refused refresh token is discarded, so that it is not sent
        %   again. Errors other than a refusal, such as a timeout, are
        %   rethrown.
        %
        %   See also hasActiveToken, authenticate

            % The recorded expiry of the refresh token is not checked: the
            % identity provider decides whether it is still valid, and a
            % refusal costs one request.
            if ~obj.isTokenActive() && obj.hasRefreshToken()
                try
                    obj.requestTokenWithRefreshToken()
                catch exception
                    if exception.identifier ~= "MATLAB:webservices:HTTP400StatusCodeError"
                        rethrow(exception)
                    end
                    obj.clearRefreshToken()
                end
            end
            isActive = obj.isTokenActive();
        end

        function copyTokenToClipboard(obj)
        %copyTokenToClipboard - Copy the access token to the clipboard
        %   copyTokenToClipboard(OBJ) copies the access token to the system
        %   clipboard. The token is the value of the AccessToken property,
        %   so it is fetched when the client has none and refreshed when it
        %   has expired.
        %
        %   See also ebrains.copyToken

            obj.writeToClipboard(obj.AccessToken)
        end
    end

    methods
        function remainingTime = get.ExpiresIn(obj)
            if isempty(obj.AccessTokenExpiresAt)
                remainingTime = duration(missing);
            else
                currentTime = datetime("now");
                remainingTime = obj.AccessTokenExpiresAt - currentTime;
            end
        end

        function accessToken = get.AccessToken(obj)
            if ismissing(obj.AccessToken_)
                obj.fetchToken()
            end
            if ~obj.hasActiveToken()
                obj.refreshToken()
            end
            accessToken = obj.AccessToken_;
        end
    end

    methods (Static)
        function reset(singletonName)
        %RESET - Delete a stored singleton client
        %   ebrains.iam.OidcTokenClient.reset(singletonName) deletes the token
        %   client stored under singletonName in the UserData of the graphics
        %   root and removes the entry, so that the next INSTANCE call creates
        %   a new client.

            arguments
                singletonName (1,1) string
            end
            rootUserData = get(0, 'UserData');
            if isstruct(rootUserData)
                if isfield(rootUserData, 'SingletonInstances')
                    if isfield(rootUserData.SingletonInstances, singletonName)
                        authClientObject = rootUserData.SingletonInstances.(singletonName);
                        delete(authClientObject)
                        rootUserData.SingletonInstances = ...
                            rmfield(rootUserData.SingletonInstances, singletonName);
                        set(0, 'UserData', rootUserData)
                    end
                end
            end
        end

        function resetAll()
        %resetAll - Delete every stored singleton client
        %   ebrains.iam.OidcTokenClient.resetAll() deletes the stored device
        %   flow and client credentials clients of every environment, so
        %   that the next INSTANCE call of either creates a new one.

            SINGLETON_BASE_NAMES = ["IAM_DeviceFlow_Client", "IAM_ClientCredentials_Client"];

            for environment = enumeration("ebrains.common.enum.Environment")'
                for baseName = SINGLETON_BASE_NAMES
                    singletonName = ebrains.iam.OidcTokenClient.getSingletonName(baseName, environment);
                    ebrains.iam.OidcTokenClient.reset(singletonName)
                end
            end
        end
    end

    methods (Static, Access = protected)
        function singletonName = getSingletonName(baseName, environment)
        %getSingletonName - Name a singleton client is stored under for an environment
        %   singletonName = getSingletonName(baseName) returns the name for
        %   the environment of the Environment preference. A token is only
        %   valid at the identity provider that issued it, so each
        %   environment has its own stored client.
        %
        %   singletonName = getSingletonName(baseName,environment) also
        %   specifies the environment.

            arguments
                baseName (1,1) string
                environment (1,1) ebrains.common.enum.Environment = ...
                    ebrains.getpref("Environment")
            end

            singletonName = baseName + "_" + environment.Name;
        end
    end
end
