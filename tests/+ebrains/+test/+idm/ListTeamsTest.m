classdef ListTeamsTest < matlab.unittest.TestCase
    % ListTeamsTest - Unit tests for ebrains.idm.listTeams
    %
    % The function receives a MockTeamsClient through its Client option, so
    % no request reaches the Identity Management API. The Environment
    % preference selects the server of a request, so each test runs with
    % the default preferences.
    %
    % The teams have the fields that idm.ebrains.eu and idm-int.ebrains.eu
    % answered GET teams?username=<the caller> with on 2026-12-08: id,
    % name, description and title. Their values are made up.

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
            entries = struct('id', {'1'; '2'}, 'name', {'my-collab'; 'other-collab'}, ...
                'description', {'Test data'; ''}, 'title', {'My collab'; 'Other collab'});
            testCase.Client.addResponse('OK', struct('preferred_username', 'ada'));
            testCase.Client.addResponse('OK', entries);

            teams = ebrains.idm.listTeams(Client=testCase.Client);

            expected = table( ...
                ["my-collab"; "other-collab"], ...
                ["My collab"; "Other collab"], ...
                ["Test data"; ""], ...
                ["1"; "2"], ...
                VariableNames=["Name", "Title", "Description", "Id"]);
            testCase.verifyEqual(teams, expected);
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/users/userinfo');
            testCase.Client.verifyRequestURL(2, 'https://idm.ebrains.eu/teams?username=ada');
        end

        function testListsTeamsOfGivenUser(testCase)
            entries = struct('id', '1', 'name', 'my-collab', 'description', '', 'title', 'My collab');
            testCase.Client.addResponse('OK', entries);

            teams = ebrains.idm.listTeams("jdoe", Client=testCase.Client);

            testCase.verifyEqual(teams.Name, "my-collab");
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
            testCase.Client.verifyRequestURL(1, 'https://idm.ebrains.eu/teams?username=jdoe');
        end

        function testDescriptionThatIsNullBecomesEmptyText(testCase)
            % A team without a description has not been looked at on either
            % host. A JSON null is how the API sends an account field
            % without a value (mitreId).
            entries = jsondecode(['[{"id":"1","name":"my-collab","title":"My collab","description":null},' ...
                '{"id":"2","name":"other-collab","title":"Other collab","description":"Test data"}]']);
            testCase.Client.addResponse('OK', entries);

            teams = ebrains.idm.listTeams("jdoe", Client=testCase.Client);

            testCase.verifyEqual(teams.Description, [""; "Test data"]);
        end

        function testNoTeamsGiveEmptyTableWithVariables(testCase)
            testCase.Client.addResponse('OK', []);

            teams = ebrains.idm.listTeams("jdoe", Client=testCase.Client);

            testCase.verifySize(teams, [0, 4]);
            testCase.verifyEqual(string(teams.Properties.VariableNames), ["Name", "Title", "Description", "Id"]);
            testCase.verifyClass(teams.Name, 'string');
        end

        function testRejectsEmptyUsername(testCase)
            testCase.verifyError(@() ebrains.idm.listTeams("", Client=testCase.Client), ...
                'MATLAB:validators:mustBeNonzeroLengthText');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 0);
        end
    end
end
