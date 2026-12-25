classdef TeamsClientTest < matlab.unittest.TestCase
    % TeamsClientTest - Unit tests for ebrains.idm.api.TeamsClient
    %
    % Uses MockTeamsClient so that no request reaches the Identity
    % Management API. The Environment preference selects the server of a
    % request, so each test runs with the default preferences.

    properties
        Client ebrains.mocks.MockTeamsClient
    end

    properties (TestParameter)
        % Texts the Identity Management API gives with a 403 (Forbidden)
        RoleRefusal = struct( ...
            'SameRole', 'This user already has this role level.', ...
            'HigherRole', ['This user already has a higher level role, please remove ' ...
                'them from this role before giving them the new role.'], ...
            'NoAccess', 'Access Denied')
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.applyFixture(ebrains.test.fixtures.PreferencesFixture());
            testCase.Client = ebrains.mocks.MockTeamsClient();
        end
    end

    methods (Test)
        function testListTeamsOfGivenUser(testCase)
            % Fields of a team in the answer of idm.ebrains.eu and
            % idm-int.ebrains.eu on 2026-12-08 to GET teams?username=<the
            % caller>, with made-up values. The listTeams tests below use
            % the same fields, and preferred_username is a field of the
            % GET users/userinfo answer of both hosts on that day.
            teams = struct('id', {'1'; '2'}, 'name', {'my-collab'; 'other-collab'}, ...
                'description', '', 'title', {'My collab'; 'Other collab'});
            testCase.Client.addResponse('OK', teams);

            result = testCase.Client.listTeams("jdoe");

            testCase.verifyEqual(result, teams);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.Client.verifyRequestMethod(1, 'GET');
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/teams?username=jdoe');
        end

        function testListTeamsOfLoggedInUser(testCase)
            teams = struct('id', '1', 'name', 'my-collab', 'description', '', 'title', 'My collab');
            testCase.Client.addResponse('OK', struct('preferred_username', 'ada'));
            testCase.Client.addResponse('OK', teams);

            result = testCase.Client.listTeams();

            testCase.verifyEqual(result, teams);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/users/userinfo');
            testCase.Client.verifyRequestURL(2, 'https://idm.ebrains.eu/teams?username=ada');
        end

        function testListTeamsInIntEnvironment(testCase)
            ebrains.useEnvironment("int")
            testCase.Client.addResponse('OK', struct('preferred_username', 'ada'));
            testCase.Client.addResponse('OK', ...
                struct('id', '1', 'name', 'my-collab', 'description', '', 'title', 'My collab'));

            testCase.Client.listTeams();

            testCase.Client.verifyRequestURL(1, 'https://idm-int.ebrains.eu/users/userinfo');
            testCase.Client.verifyRequestURL(2, 'https://idm-int.ebrains.eu/teams?username=ada');
        end

        function testListTeamsRejectsEmptyUsername(testCase)
            testCase.verifyError(@() testCase.Client.listTeams(""), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testListTeamsOfAnotherUserForbidden(testCase)
            % Answer of idm.ebrains.eu on 2026-12-08 to a user who asks for
            % the teams of another account, without its timestamp
            body = struct('statusCode', 403, ...
                'message', 'Administrator rights required to retrieve teams for user ''jdoe''');
            testCase.Client.addResponse('Forbidden', body);

            testCase.verifyError(@() testCase.Client.listTeams("jdoe"), ...
                'EBRAINS:Idm:listTeams:Forbidden');
        end

        function testListTeamsStopsWhenUserInfoFails(testCase)
            % Answer of idm.ebrains.eu on 2026-12-08 to a token that is not
            % valid, without its timestamp. The error names listTeams, the
            % method the caller sees, not the request that failed.
            body = struct('statusCode', 401, 'message', 'Unauthorized');
            testCase.Client.addResponse('Unauthorized', body);

            testCase.verifyError(@() testCase.Client.listTeams(), ...
                'EBRAINS:Idm:listTeams:Unauthorized');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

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

        function testAddTeamUserSendsPutWithoutBody(testCase)
            testCase.Client.addResponse('NoContent', '');

            testCase.Client.addTeamUser("my-collab", "editor", "jdoe");

            testCase.Client.verifyRequestMethod(1, 'PUT');
            testCase.Client.verifyRequestURL(1, ...
                'https://idm.ebrains.eu/teams/my-collab/editor/users/jdoe');
            request = testCase.Client.getRequest(1);
            testCase.verifyEmpty(request.RequestMessage.Body);
        end

        function testAddTeamUserInIntEnvironment(testCase)
            ebrains.useEnvironment("int")
            testCase.Client.addResponse('NoContent', '');

            testCase.Client.addTeamUser("my-collab", "editor", "jdoe");

            testCase.Client.verifyRequestURL(1, ...
                'https://idm-int.ebrains.eu/teams/my-collab/editor/users/jdoe');
        end

        function testAddTeamUserIsSentWithTheBodyWarningOff(testCase)
            % MATLAB warns when a PUT without a body is sent, which is the
            % request the endpoint takes.
            testCase.applyFixture(ebrains.test.fixtures.EnabledWarningFixture('MATLAB:http:BodyExpectedFor'));
            testCase.Client.addResponse('NoContent', '');

            testCase.Client.addTeamUser("my-collab", "editor", "jdoe");

            testCase.verifyEqual(testCase.Client.getRequest(1).BodyWarningState, "off");
        end

        function testAddTeamUserRejectsUnknownRole(testCase)
            testCase.verifyError(@() testCase.Client.addTeamUser("my-collab", "owner", "jdoe"), ...
                'MATLAB:validators:mustBeMember');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end

        function testAddTeamUserUnknownUser(testCase)
            % Answer of idm-int.ebrains.eu on 2026-12-08 for a username no
            % account has, without its timestamp
            body = struct('statusCode', 404, ...
                'message', 'No user found with the following username : nobody');
            testCase.Client.addResponse('NotFound', body);

            testCase.verifyError(@() testCase.Client.addTeamUser("my-collab", "editor", "nobody"), ...
                'EBRAINS:Idm:addTeamUser:NotFound');
        end

        function testAddTeamUserReportsWhyTheRoleWasRefused(testCase, RoleRefusal)
            % Answers of idm-int.ebrains.eu on 2026-12-08, without their
            % timestamps. The status is the same for each cause, so the
            % message of the error has to hold the text of the API.
            testCase.Client.addResponse('Forbidden', struct('statusCode', 403, 'message', RoleRefusal));

            try
                testCase.Client.addTeamUser("my-collab", "viewer", "jdoe");
                testCase.verifyFail("addTeamUser raised no error");
            catch exception
                testCase.verifyEqual(string(exception.identifier), "EBRAINS:Idm:addTeamUser:Forbidden");
                testCase.verifySubstring(exception.message, RoleRefusal);
            end
        end
    end
end
