classdef SpacesClientTest < matlab.unittest.TestCase
    % SpacesClientTest - Unit tests for ebrains.kg.api.SpacesClient
    %
    % Uses MockSpacesClient so that no request reaches the EBRAINS
    % Knowledge Graph API.

    properties
        Client ebrains.mocks.MockSpacesClient
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.Client = ebrains.mocks.MockSpacesClient();
        end
    end

    methods (Test)
        function testListSpacesSuccess(testCase)
            spaces = struct('http___schema_org_name', {'common', 'myspace'});
            testCase.Client.addResponse('OK', struct('data', spaces));

            result = testCase.Client.listSpaces();

            testCase.verifyEqual(result, spaces);
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, '/spaces');
        end

        function testListSpacesWithOptionalParams(testCase)
            testCase.Client.addResponse('OK', struct('data', []));

            testCase.Client.listSpaces(permissions=true, from=uint64(50), size=uint64(50));

            % A logical is sent as 1, as for the other clients' logical
            % parameters; kg-core (Spring) reads "1" as true.
            testCase.Client.verifyRequestURL(1, 'permissions=1');
            testCase.Client.verifyRequestURL(1, 'from=50');
            testCase.Client.verifyRequestURL(1, 'size=50');
        end

        function testListSpacesUsesTheGivenServer(testCase)
            testCase.Client.addResponse('OK', struct('data', []));

            testCase.Client.listSpaces(Server="preprod");

            testCase.Client.verifyRequestURL(1, 'core.kg-ppd.ebrains.eu');
        end

        function testListSpacesRawOutput(testCase)
            body = '{"data":[{"http://schema.org/name":"common"}],"total":1}';
            testCase.Client.addResponse('OK', body);

            result = testCase.Client.listSpaces(RawOutput=true);

            testCase.verifyEqual(result, body);
            request = testCase.Client.getRequest(1);
            testCase.verifyFalse(request.Options.ConvertResponse);
        end

        function testListSpacesUnauthorized(testCase)
            testCase.Client.addResponse('Unauthorized', []);

            testCase.verifyError(@() testCase.Client.listSpaces(), ...
                'EBRAINS:KG_API:listSpaces:Unauthorized');
        end
    end
end
