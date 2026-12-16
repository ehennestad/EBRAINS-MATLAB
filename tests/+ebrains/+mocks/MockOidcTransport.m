classdef MockOidcTransport < handle
    % MockOidcTransport - Canned identity-provider answers for token client mocks
    %
    % Mix this class into a subclass of a token client and forward the
    % client's protected requestOpenIdConfiguration, requestToken,
    % showErrorDialog, and writeToClipboard to the methods here. The mock
    % then answers from queued responses instead of contacting EBRAINS IAM,
    % and keeps every request, dialog, and clipboard text for later
    % assertions.

    properties
        OpenIdConfiguration = struct(...
            'token_endpoint', 'https://iam.test/token', ...
            'device_authorization_endpoint', 'https://iam.test/device')
        TokenResponses = {}     % Queue for requestToken: a struct, or an MException to throw
        TokenRequests = {}      % The form fields of every requestToken call
        ConfigurationRequestCount = 0
        ConfigurationUrls string = string.empty(1, 0)  % The URL of every request for the configuration
        ErrorDialogs = struct('Title', {}, 'Message', {})
        ClipboardTexts string = string.empty(1, 0)  % Every text written to the clipboard
    end

    methods
        function addTokenResponse(obj, response)
            % Queue the answer of the next requestToken call
            %
            % Input Arguments:
            %   response - Struct decoded from the token endpoint, or an
            %              MException that the call should throw
            obj.TokenResponses{end+1} = response;
        end
    end

    methods (Access = protected)
        function config = fakeOpenIdConfiguration(obj, configurationUrl)
            obj.ConfigurationRequestCount = obj.ConfigurationRequestCount + 1;
            obj.ConfigurationUrls(end+1) = configurationUrl;
            config = obj.OpenIdConfiguration;
        end

        function response = respondToTokenRequest(obj, formFields)
            obj.TokenRequests{end+1} = formFields;
            if isempty(obj.TokenResponses)
                error('MockOidcTransport:NoMoreResponses', ...
                    'No more token responses queued; %d requests were made.', numel(obj.TokenRequests));
            end
            response = obj.TokenResponses{1};
            obj.TokenResponses(1) = [];
            if isa(response, 'MException')
                throw(response)
            end
        end

        function recordErrorDialog(obj, titleMessage, errorMessage)
            obj.ErrorDialogs(end+1) = struct('Title', string(titleMessage), 'Message', string(errorMessage));
        end

        function recordClipboardText(obj, text)
            obj.ClipboardTexts(end+1) = string(text);
        end
    end
end
