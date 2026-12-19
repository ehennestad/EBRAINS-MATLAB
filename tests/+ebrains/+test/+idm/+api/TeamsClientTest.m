classdef TeamsClientTest < matlab.unittest.TestCase
    % TeamsClientTest - Unit tests for ebrains.idm.api.TeamsClient
    %
    % Uses MockTeamsClient so that no request reaches the Identity
    % Management API. The Environment preference selects the server of a
    % request, so each test runs with the default preferences.

    properties
        Client ebrains.mocks.MockTeamsClient
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.applyFixture(ebrains.test.fixtures.PreferencesFixture());
            testCase.Client = ebrains.mocks.MockTeamsClient();
        end
    end

    methods (Test)
        function testGetTeamMembershipSuccess(testCase)
            users = struct('username', {'ada'; 'grace'}, 'firstName', {'Ada'; 'Grace'});
            membership = struct('users', users, 'units', [], 'groups', []);
            testCase.Client.addResponse('OK', membership);

            result = testCase.Client.getTeamMembership("my-collab", "editor");

            testCase.verifyEqual(result, membership);
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/teams/my-collab/editor');
        end

        function testGetTeamMembershipInIntEnvironment(testCase)
            ebrains.useEnvironment("int")
            testCase.Client.addResponse('OK', struct('users', [], 'units', [], 'groups', []));

            testCase.Client.getTeamMembership("my-collab", "editor");

            testCase.Client.verifyRequestURL(1, 'https://idm-int.ebrains.eu/teams/my-collab/editor');
        end

        function testGetTeamMembershipRejectsUnknownRole(testCase)
            testCase.verifyError(@() testCase.Client.getTeamMembership("my-collab", "owner"), ...
                'MATLAB:validators:mustBeMember');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testGetTeamMembershipRejectsEmptyTeamName(testCase)
            testCase.verifyError(@() testCase.Client.getTeamMembership("", "viewer"), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testGetTeamMembershipUnauthorized(testCase)
            % Answer of idm.ebrains.eu on 2026-12-04 to a request without a token
            body = struct('statusCode', 401, ...
                'timestamp', '2026-12-04T14:34:35.696Z', 'message', 'Unauthorized');
            testCase.Client.addResponse('Unauthorized', body);

            testCase.verifyError(@() testCase.Client.getTeamMembership("my-collab", "viewer"), ...
                'EBRAINS:Idm:getTeamMembership:Unauthorized');
        end

        function testGetTeamMembershipForbidden(testCase)
            % Answer of idm.ebrains.eu on 2026-12-08 for a team that does not
            % exist, without its timestamp
            body = struct('statusCode', 403, 'message', 'Access Denied');
            testCase.Client.addResponse('Forbidden', body);

            testCase.verifyError(@() testCase.Client.getTeamMembership("missing", "viewer"), ...
                'EBRAINS:Idm:getTeamMembership:Forbidden');
        end
    end
end
