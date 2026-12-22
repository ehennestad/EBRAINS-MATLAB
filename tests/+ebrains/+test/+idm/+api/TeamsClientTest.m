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

        function testAddTeamUserRestoresTheBodyWarning(testCase)
            % The body-less PUT turns the warning off for the request only,
            % also when the request ends in an error.
            warningId = 'MATLAB:http:BodyExpectedFor';
            originalState = warning('query', warningId);
            testCase.addTeardown(@() warning(originalState));
            warning('on', warningId);
            testCase.Client.addResponse('NoContent', '');
            testCase.Client.addResponse('NotFound', struct('statusCode', 404, ...
                'message', 'No user found with the following username : nobody'));

            testCase.Client.addTeamUser("my-collab", "editor", "jdoe");
            testCase.verifyEqual(warning('query', warningId).state, 'on');

            testCase.verifyError(@() testCase.Client.addTeamUser("my-collab", "editor", "nobody"), ...
                'EBRAINS:Idm:addTeamUser:NotFound');
            testCase.verifyEqual(warning('query', warningId).state, 'on');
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
