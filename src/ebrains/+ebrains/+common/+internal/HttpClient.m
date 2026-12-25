classdef (Abstract) HttpClient < handle
% HttpClient - Request building, sending and error reporting shared by API clients
%
%   Each EBRAINS service client derives from this class and adds one method
%   per endpoint. A method builds its request with initializeRequestMessage,
%   resolves the endpoint with ebrains.common.internal.buildApiUri, sends the
%   request with sendRequest and reports a failed response with throwError.
%   A PUT or POST request for an endpoint that takes no body is sent with
%   sendRequestWithoutBody instead.
%
%   A request carries an access token when ebrains.iam.getTokenClient finds
%   one. With the AutoLogin preference false (the default), no request
%   starts a login, and a request is sent without a token when none is
%   available. The Data Proxy answers requests without a token for public
%   buckets, and the Collaboratory for public collabs. A request without a
%   token that the service refuses with 401 (Unauthorized) or 403
%   (Forbidden) is reported with a message that asks the user to run
%   ebrains.login. With AutoLogin true, a request without an
%   available token opens the login first.
%
%   sendRequest sends a request again after a transient failure. Which
%   failures count depends on the request:
%
%       GET, HEAD, and a request sent with IsReadOnly=true
%           429 (Too Many Requests), 502 (Bad Gateway), 503 (Service
%           Unavailable), 504 (Gateway Timeout), and a send that times
%           out (MATLAB:webservices:Timeout)
%       PUT, DELETE
%           429 and 503
%       Any other request, such as a POST or PATCH
%           None; the request is sent once
%
%   A 429 or 503 means that the server did not handle the request. A 502,
%   a 504 or a timeout does not tell whether the request was carried out,
%   and repeating some PUT and DELETE requests has an effect or reports a
%   failure: a repeated copy of a bucket object queues a second copy, and
%   a repeated delete is answered 404 (Not Found). Repeating a POST can
%   create a second resource.
%
%   A request is sent again at most MaxRetries times, and at most once
%   after a 504 or a timeout, since a request that takes the server
%   longer than the time limit fails again when it is sent unchanged. A
%   request sent with RetryAfterTimeout=false is not sent again after a 504
%   or a timeout. The first retry waits RetryDelay seconds, and each further
%   one twice as long as the one before. Set MaxRetries to 0 to send every
%   request once.
%
%   Subclasses set ErrorIdPrefix, which starts the identifier of every error
%   thrown for a failed response: <ErrorIdPrefix>:<operation>:<status name>.
%
%   Test doubles override getDefaultHeader and transmitRequest so that no
%   token is needed and no request reaches a server.
%
%   See also ebrains.kg.api.base.BaseClient, ebrains.bucket.api.BucketsClient,
%   ebrains.collab.api.CollabsClient, ebrains.idm.api.TeamsClient

    properties (Abstract, Constant, Access = protected)
        ErrorIdPrefix (1,1) string
    end

    properties
        % MaxRetries - Most times a request is sent again after a transient failure
        %
        % Requests that only read (GET, HEAD, and the POSTs sent with
        % IsReadOnly=true) are sent again after 429, 502, 503, 504 or a
        % timeout, though only once after a 504 or a timeout. PUT and
        % DELETE requests are sent again after 429 and 503. Other
        % requests are sent once. 0 turns retries off.
        MaxRetries (1,1) double {mustBeInteger, mustBeNonnegative} = 3

        % RetryDelay - Seconds to wait before the first retry; each further retry waits twice as long
        RetryDelay (1,1) double {mustBeNonnegative} = 1
    end

    properties (Constant, Access = private)
        % Most times a request is sent again after a 504 or a timeout
        MAX_TIMEOUT_RETRIES = 1
    end

    properties (SetAccess = private)
        % LastSentRequestHasToken - Whether the request sent last carried an access token
        %
        % The response to a request does not say, and a refusal is reported
        % differently for a request that was sent without one. Every method
        % reports the response of the request it has just sent, so the
        % request sent last is the one being reported. A caller that
        % catches the error of a method reads the property to tell whether
        % logging in could change the outcome.
        LastSentRequestHasToken (1,1) logical = false
    end

    methods (Sealed, Access = protected)
        function response = sendRequest(obj, request, apiUri, httpOptions, options)
        % sendRequest - Send a request and return the response
        %
        %   A request sent without httpOptions gets the options of
        %   getDefaultHttpOptions.
        %
        %   A request that meets a transient failure is sent again by the
        %   rules in the help of the class. The response returned, or the
        %   timeout raised, is the one of the last attempt.
        %
        %   response = obj.sendRequest(..., IsReadOnly=true) says that the
        %   request changes nothing on the server, so that it is retried
        %   as a GET is. Pass it for a POST that only reads, such as a
        %   bulk read or a query.
        %
        %   response = obj.sendRequest(..., RetryAfterTimeout=false) returns
        %   a 504 response, or raises a timeout, without sending the
        %   request again. Pass it when the caller answers a timeout by
        %   asking for less.
        %
        %   Sealed, so that a test double replaces only the transport
        %   (transmitRequest) and every request records whether it carried
        %   a token.
            arguments
                obj (1,1) ebrains.common.internal.HttpClient
                request (1,1) matlab.net.http.RequestMessage
                apiUri (1,1) matlab.net.URI
                httpOptions matlab.net.http.HTTPOptions = matlab.net.http.HTTPOptions.empty
                options.IsReadOnly (1,1) logical = false
                options.RetryAfterTimeout (1,1) logical = true
            end

            if isempty(httpOptions)
                httpOptions = obj.getDefaultHttpOptions();
            end

            obj.LastSentRequestHasToken = ~isempty(request.getFields("Authorization"));

            retryStatusCodes = getRetryStatusCodes(request, options.IsReadOnly);
            if options.RetryAfterTimeout
                maxTimeoutRetries = obj.MAX_TIMEOUT_RETRIES;
            else
                maxTimeoutRetries = 0;
            end

            numTimeouts = 0;
            for numRetries = 0:obj.MaxRetries
                sendError = MException.empty;
                try
                    response = obj.transmitRequest(request, apiUri, httpOptions);
                    statusCode = response.StatusCode;
                catch sendError
                    if sendError.identifier ~= "MATLAB:webservices:Timeout"
                        rethrow(sendError)
                    end
                    % A timeout on this side and one at the gateway say the
                    % same about the request, so both follow the same rules.
                    statusCode = matlab.net.http.StatusCode.GatewayTimeout;
                end

                if statusCode == matlab.net.http.StatusCode.GatewayTimeout
                    numTimeouts = numTimeouts + 1;
                end
                canRetry = numRetries < obj.MaxRetries ...
                    && numTimeouts <= maxTimeoutRetries ...
                    && ismember(statusCode, retryStatusCodes);
                if ~canRetry
                    break
                end
                pause(obj.RetryDelay * 2^numRetries)
            end

            if ~isempty(sendError)
                rethrow(sendError)
            end
        end

        function response = sendRequestWithoutBody(obj, request, apiUri, httpOptions)
        % sendRequestWithoutBody - Send a PUT or POST request that has no body
        %
        %   MATLAB warns (MATLAB:http:BodyExpectedFor) when a PUT or POST
        %   request is sent without a body, so that a forgotten body is
        %   noticed. A method for an endpoint that takes such a request
        %   sends it with this method: the warning is off while the request
        %   is sent and has its earlier state afterwards, also when sending
        %   raises an error. Requests sent with sendRequest keep the
        %   warning.
            arguments
                obj (1,1) ebrains.common.internal.HttpClient
                request (1,1) matlab.net.http.RequestMessage
                apiUri (1,1) matlab.net.URI
                httpOptions matlab.net.http.HTTPOptions = matlab.net.http.HTTPOptions.empty
            end

            warnState = warning('off', 'MATLAB:http:BodyExpectedFor');
            warningCleanup = onCleanup(@() warning(warnState));

            response = obj.sendRequest(request, apiUri, httpOptions);
        end
    end

    methods (Access = protected)
        function request = initializeRequestMessage(obj, method, options)
        % initializeRequestMessage - Create a request with the default headers
        %
        %   request = obj.initializeRequestMessage(method) creates a request
        %   for the given HTTP method (e.g. "GET") without a body.
        %
        %   request = obj.initializeRequestMessage(method, JSONPayload=json)
        %   also sets the given JSON text as the body of the request.

            arguments
                obj (1,1) ebrains.common.internal.HttpClient
                method (1,1) string
                options.JSONPayload (1,1) string = missing
            end

            headers = obj.getDefaultHeader();
            request = matlab.net.http.RequestMessage(char(method), headers);

            if ~ismissing(options.JSONPayload)
                % The payload is already JSON text, so it is assigned to the
                % body as is instead of being encoded again by MessageBody.
                body = matlab.net.http.MessageBody();
                body.Payload = char(options.JSONPayload);
                request.Body = body;
            end
        end

        function headers = getDefaultHeader(~)
        % getDefaultHeader - Header fields for a JSON request, with a token when one is available
            headers = [ ...
                matlab.net.http.HeaderField("Content-Type", "application/json"), ...
                matlab.net.http.HeaderField("Accept", "application/json") ...
                ];

            % Unless the AutoLogin preference asks for it, no login is started
            % for a request: public data needs no token, and a refusal of a
            % request without one is reported with a message that asks the
            % user to log in (see createResponseError).
            tokenClient = ebrains.iam.getTokenClient( ...
                Interactive=ebrains.getpref("AutoLogin"));
            if ~isempty(tokenClient)
                % The Authorization field comes ready from the token
                % client, so the bare token is never handled here.
                headers = [headers, tokenClient.getAuthHeaderField()];
            end
        end

        function httpOptions = getDefaultHttpOptions(~)
        % getDefaultHttpOptions - Options for a request sent without its own
        %
        %   Empty, which sends the request with the defaults of
        %   matlab.net.http.HTTPOptions. A subclass overrides this method to
        %   give its requests other options, such as a timeout.
            httpOptions = matlab.net.http.HTTPOptions.empty;
        end

        function response = transmitRequest(obj, request, apiUri, httpOptions)
        % transmitRequest - Send a request over the network and return the response
        %
        %   Called by sendRequest only. Test doubles override this method
        %   to answer without a server.
            arguments
                obj (1,1) ebrains.common.internal.HttpClient %#ok<INUSA>
                request (1,1) matlab.net.http.RequestMessage
                apiUri (1,1) matlab.net.URI
                httpOptions matlab.net.http.HTTPOptions = matlab.net.http.HTTPOptions.empty
            end

            if isempty(httpOptions)
                response = request.send(apiUri);
            else
                response = request.send(apiUri, httpOptions);
            end
        end

        function throwError(obj, operationName, response, options)
        % throwError - Throw the error for a failed response
        %
        %   obj.throwError(operationName, response) throws an error whose
        %   identifier is <ErrorIdPrefix>:<operationName>:<status name> and
        %   whose message holds the status name and the text of the
        %   response body. When the request was sent without a token and
        %   the status is 401 (Unauthorized) or 403 (Forbidden), the
        %   message asks the user to run ebrains.login instead.
        %
        %   obj.throwError(..., Description=text) puts the given text in
        %   the message instead of the response body.

            arguments
                obj (1,1) ebrains.common.internal.HttpClient
                operationName (1,1) string
                response (1,1) matlab.net.http.ResponseMessage
                options.Description (1,1) string = missing
            end

            exception = obj.createResponseError(operationName, response, ...
                Description=options.Description);

            % Thrown as caller so that the error points at the API method
            % the user called rather than at this helper.
            throwAsCaller(exception)
        end

        function exception = createResponseError(obj, operationName, response, options)
        % createResponseError - Build the exception for a failed response
            arguments
                obj (1,1) ebrains.common.internal.HttpClient
                operationName (1,1) string
                response (1,1) matlab.net.http.ResponseMessage
                options.Description (1,1) string = missing
            end

            % char gives the name of the status (e.g. NotFound), whereas
            % string would give its number.
            statusName = string(char(response.StatusCode));
            errorId = sprintf('%s:%s:%s', obj.ErrorIdPrefix, operationName, statusName);

            % Without a token, the Data Proxy refuses a read of a private
            % bucket with 401 and a request for an upload URL with 403, and
            % the KG answers 401 with an empty body. None of these tells the
            % user that logging in is the fix, so the message leads with it.
            % The text of the server follows, since a refusal can have
            % another cause, such as a proxy that limits the request rate.
            % A request that did carry a token keeps only the text of the
            % server, which is the only account of why that token was
            % refused.
            refusalStatusCodes = [ ...
                matlab.net.http.StatusCode.Unauthorized, ...
                matlab.net.http.StatusCode.Forbidden];
            isRefusedWithoutToken = ~obj.LastSentRequestHasToken ...
                && ismember(response.StatusCode, refusalStatusCodes);

            if ~ismissing(options.Description)
                description = options.Description;
            elseif isRefusedWithoutToken
                description = "This request requires authentication. " + ...
                    "Run ebrains.login() to log in to EBRAINS, then try again. " + ...
                    "To log in automatically when a request needs it, run " + ...
                    "ebrains.setpref(AutoLogin=true).";
                serverText = ebrains.common.internal.getResponseBodyText(response);
                if strlength(serverText) > 0
                    description = description + " The server answered: " + serverText;
                end
            else
                description = ebrains.common.internal.getResponseBodyText(response);
            end

            if strlength(description) == 0
                errorMessage = statusName;
            else
                errorMessage = statusName + ": " + description;
            end

            % The message goes through a format specifier so that "%" or "\"
            % in the server's text is not interpreted by MException.
            exception = MException(errorId, '%s', char(errorMessage));
        end
    end

    methods (Static, Access = protected)
        function httpOptions = getOptionsForRawResponse()
        % getOptionsForRawResponse - Options that leave the response body unconverted
            httpOptions = matlab.net.http.HTTPOptions('ConvertResponse', false);
        end
    end
end

function statusCodes = getRetryStatusCodes(request, isReadOnly)
% getRetryStatusCodes - Statuses after which a request is sent again
%
%   A request that only reads can be repeated whether or not the server
%   carried it out. A PUT or DELETE is repeated only when the status says
%   that the server did not carry it out.

    arguments
        request (1,1) matlab.net.http.RequestMessage
        isReadOnly (1,1) logical
    end

    refusedStatusCodes = [ ...
        matlab.net.http.StatusCode.TooManyRequests, ...
        matlab.net.http.StatusCode.ServiceUnavailable];
    unknownOutcomeStatusCodes = [ ...
        matlab.net.http.StatusCode.BadGateway, ...
        matlab.net.http.StatusCode.GatewayTimeout];

    method = string(char(request.Method));
    if isReadOnly || ismember(method, ["GET", "HEAD"])
        statusCodes = [refusedStatusCodes, unknownOutcomeStatusCodes];
    elseif ismember(method, ["PUT", "DELETE"])
        statusCodes = refusedStatusCodes;
    else
        statusCodes = matlab.net.http.StatusCode.empty;
    end
end
