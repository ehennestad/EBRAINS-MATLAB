classdef ListTeamsTest < matlab.unittest.TestCase
    % ListTeamsTest - Unit tests for ebrains.idm.listTeams
    %
    % The function receives a MockTeamsClient through its Client option, so
    % no request reaches the Identity Management API. The Environment
    % preference selects the server of a request, so each test runs with
    % the default preferences.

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
        function testListsTeamsOfLoggedInUser(testCase)
            teams = struct('id', '1', 'name', 'my-collab', 'description', '', 'title', 'My collab');
            testCase.Client.addResponse('OK', struct('preferred_username', 'ada'));
            testCase.Client.addResponse('OK', teams);

            result = ebrains.idm.listTeams(Client=testCase.Client);

            testCase.verifyEqual(result, teams);
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/users/userinfo');
            testCase.Client.verifyRequestURL(2, 'https://idm.ebrains.eu/teams?username=ada');
        end

        function testListsTeamsOfGivenUser(testCase)
            teams = struct('id', '1', 'name', 'my-collab', 'description', '', 'title', 'My collab');
            testCase.Client.addResponse('OK', teams);

            result = ebrains.idm.listTeams("jdoe", Client=testCase.Client);

            testCase.verifyEqual(result, teams);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/teams?username=jdoe');
        end

        function testRejectsEmptyUsername(testCase)
            testCase.verifyError(@() ebrains.idm.listTeams("", Client=testCase.Client), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end
    end
end
