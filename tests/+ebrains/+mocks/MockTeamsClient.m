classdef MockTeamsClient < ebrains.idm.api.TeamsClient & ebrains.mocks.MockHttpTransport
    % MockTeamsClient - Test double that mocks HTTP responses
    %
    % This mock client subclasses TeamsClient and overrides transmitRequest
    % to return canned responses instead of making real HTTP calls.
    %
    % Example:
    %   mockClient = ebrains.mocks.MockTeamsClient();
    %   mockClient.addResponse('OK', struct('users', [], 'units', [], 'groups', []));
    %   membership = mockClient.getTeamMembership("my-collab", "editor");

    methods (Access = protected)
        function headers = getDefaultHeader(obj)
            headers = obj.getMockHeaders();
        end

        function response = transmitRequest(obj, requestObj, apiURL, httpOpts)
            arguments
                obj (1,1) ebrains.mocks.MockTeamsClient
                requestObj (1,1) matlab.net.http.RequestMessage
                apiURL (1,1) matlab.net.URI
                httpOpts matlab.net.http.HTTPOptions = matlab.net.http.HTTPOptions.empty
            end

            response = obj.recordAndRespond(requestObj, apiURL, httpOpts);
        end
    end
end
